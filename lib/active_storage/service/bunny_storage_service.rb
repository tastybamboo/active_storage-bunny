# frozen_string_literal: true

require "digest"
require "net/http"
require "uri"
require "json"

module ActiveStorage
  class Service
    # ActiveStorage service for Bunny Storage using the native HTTP API.
    #
    # Bunny's native API works with all regions (unlike their S3-compatible API
    # which returns 501 for some regions like UK). All operations use:
    #
    #   https://{region}.storage.bunnycdn.com/{zone_name}/{key}
    #
    # with an AccessKey header for authentication.
    class BunnyStorageService < Service
      def initialize(storage_zone:, api_key:, region: nil, cdn_host: nil, public: false, **)
        @storage_zone = storage_zone
        @api_key = api_key
        @region = region
        @cdn_host = cdn_host&.chomp("/")
        @public = public
      end

      def upload(key, io, checksum: nil, **)
        instrument :upload, key: key, checksum: checksum do
          body = io.read

          # Verify ActiveStorage's MD5 checksum before uploading
          if checksum.present?
            md5 = Digest::MD5.base64digest(body)
            raise ActiveStorage::IntegrityError unless md5 == checksum
          end

          # Compute SHA256 hex checksum for Bunny's integrity verification
          sha256_hex = Digest::SHA256.hexdigest(body).upcase
          headers = {
            "Content-Type" => "application/octet-stream",
            "Checksum" => sha256_hex
          }

          response = perform_request(Net::HTTP::Put, key, headers: headers, body: body)

          unless response.is_a?(Net::HTTPSuccess) || response.code == "201"
            raise ActiveStorage::IntegrityError if response.code == "400"
            raise "Bunny Storage upload failed: #{response.code} #{response.body}"
          end
        end
      end

      def download(key, &block)
        if block_given?
          instrument :streaming_download, key: key do
            stream(key, &block)
          end
        else
          instrument :download, key: key do
            response = perform_request(Net::HTTP::Get, key)

            if response.is_a?(Net::HTTPSuccess)
              response.body
            else
              raise ActiveStorage::FileNotFoundError if response.code == "404"
              raise "Bunny Storage download failed: #{response.code} #{response.body}"
            end
          end
        end
      end

      def download_chunk(key, range)
        instrument :download_chunk, key: key, range: range do
          headers = {"Range" => "bytes=#{range.begin}-#{range.end}"}
          response = perform_request(Net::HTTP::Get, key, headers: headers)

          if response.is_a?(Net::HTTPSuccess) || response.code == "206"
            response.body
          else
            raise ActiveStorage::FileNotFoundError if response.code == "404"
            raise "Bunny Storage download_chunk failed: #{response.code} #{response.body}"
          end
        end
      end

      def delete(key)
        instrument :delete, key: key do
          response = perform_request(Net::HTTP::Delete, key)
          unless response.is_a?(Net::HTTPSuccess) || response.code == "404"
            Rails.logger.warn("[BunnyStorage] Delete failed for key=#{key}: #{response.code} #{response.body}")
          end
        end
      end

      def delete_prefixed(prefix)
        instrument :delete_prefixed, prefix: prefix do
          listing = list_files(prefix)

          listing.each do |entry|
            path = entry["Path"].to_s
            object_name = entry["ObjectName"].to_s
            # Strip leading /zone_name/ and any trailing slash from the path
            relative_dir = path.sub(%r{\A/?#{Regexp.escape(@storage_zone)}/?}, "").chomp("/")
            relative_key = [relative_dir, object_name].reject(&:blank?).join("/")
            delete(relative_key) unless relative_key.blank?
          end
        end
      end

      def exist?(key)
        instrument :exist, key: key do |payload|
          response = perform_request(Net::HTTP::Head, key)
          result = response.is_a?(Net::HTTPSuccess)
          payload[:exist] = result
          result
        end
      end

      def compose(source_keys, destination_key, **)
        instrument :compose, {source_keys: source_keys, destination_key: destination_key} do
          combined = source_keys.each_with_object(+"") do |source_key, buf|
            buf << download(source_key)
          end

          upload(destination_key, StringIO.new(combined))
        end
      end

      private

      def public_url(key, **)
        if @cdn_host.present?
          "#{@cdn_host}/#{key}"
        else
          storage_url_for(key)
        end
      end

      def private_url(key, expires_in:, filename:, disposition:, content_type:, **)
        # Bunny Storage doesn't support signed URLs. Files are served publicly via CDN.
        if @cdn_host.present?
          "#{@cdn_host}/#{key}"
        else
          raise NotImplementedError, "Bunny Storage requires a cdn_host for serving files, " \
            "or must be configured with public: true"
        end
      end

      # Base URL for the Bunny Storage HTTP API
      def storage_host
        if @region.present?
          "#{@region}.storage.bunnycdn.com"
        else
          "storage.bunnycdn.com"
        end
      end

      def storage_url_for(key)
        "https://#{storage_host}/#{@storage_zone}/#{key}"
      end

      # Perform an HTTP request against the Bunny Storage API
      def perform_request(method_class, key, headers: {}, body: nil)
        uri = URI(storage_url_for(key))
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = true
        http.open_timeout = 10
        http.read_timeout = 30

        request = method_class.new(uri.request_uri)
        request["AccessKey"] = @api_key
        headers.each { |k, v| request[k] = v }
        request.body = body if body

        http.request(request)
      end

      # Stream a download in chunks
      def stream(key)
        uri = URI(storage_url_for(key))

        Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
          request = Net::HTTP::Get.new(uri.request_uri)
          request["AccessKey"] = @api_key

          http.request(request) do |response|
            if response.code == "404"
              raise ActiveStorage::FileNotFoundError
            end

            unless response.is_a?(Net::HTTPSuccess)
              raise "Bunny Storage streaming download failed: #{response.code}"
            end

            response.read_body do |chunk|
              yield chunk
            end
          end
        end
      end

      # List files under a given path prefix (Bunny returns JSON array)
      def list_files(prefix)
        # Ensure prefix ends with / for directory listing
        listing_path = prefix.end_with?("/") ? prefix : "#{prefix}/"
        uri = URI(storage_url_for(listing_path))

        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = true
        http.open_timeout = 10
        http.read_timeout = 30

        request = Net::HTTP::Get.new(uri.request_uri)
        request["AccessKey"] = @api_key
        request["Accept"] = "application/json"

        response = http.request(request)

        if response.is_a?(Net::HTTPSuccess)
          JSON.parse(response.body)
        elsif response.code == "404"
          []
        else
          raise "Bunny Storage list failed: #{response.code} #{response.body}"
        end
      end
    end
  end
end
