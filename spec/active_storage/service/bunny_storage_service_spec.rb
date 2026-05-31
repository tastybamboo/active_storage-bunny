# frozen_string_literal: true

require "spec_helper"
require "webmock/rspec"
require "active_storage/service/bunny_storage_service"

# Allow localhost connections so Capybara system specs can still reach the test server
# when this file is loaded (webmock/rspec globally disables net connect)
WebMock.allow_net_connect!(allow_localhost: true)

RSpec.describe ActiveStorage::Service::BunnyStorageService do
  let(:storage_zone) { "my-zone" }
  let(:api_key) { "test-api-key-12345" }
  let(:region) { "uk" }
  let(:cdn_host) { "https://cdn.example.com" }

  let(:service) do
    described_class.new(
      storage_zone: storage_zone,
      api_key: api_key,
      region: region,
      cdn_host: cdn_host,
      public: true
    )
  end

  let(:base_url) { "https://#{region}.storage.bunnycdn.com/#{storage_zone}" }
  let(:key) { "uploads/abc123/photo.jpg" }

  before do
    # ActiveStorage instrumentation requires a service name
    service.name = "bunny_storage"
  end

  describe "#initialize" do
    it "stores the configuration" do
      expect(service.public?).to be true
    end

    it "strips trailing slash from cdn_host" do
      svc = described_class.new(
        storage_zone: storage_zone,
        api_key: api_key,
        cdn_host: "https://cdn.example.com/",
        public: true
      )
      svc.name = "bunny_storage"
      url = svc.url(key)
      expect(url).to eq("https://cdn.example.com/#{key}")
    end

    context "without a region" do
      let(:service) do
        described_class.new(
          storage_zone: storage_zone,
          api_key: api_key,
          cdn_host: cdn_host,
          public: true
        )
      end

      it "uses the default storage host" do
        stub_request(:head, "https://storage.bunnycdn.com/#{storage_zone}/#{key}")
          .with(headers: {"Accesskey" => api_key})
          .to_return(status: 200)

        expect(service.exist?(key)).to be true
      end
    end
  end

  describe "#upload" do
    let(:content) { "file content here" }
    let(:io) { StringIO.new(content) }

    it "PUTs the file to Bunny Storage with the AccessKey header" do
      stub = stub_request(:put, "#{base_url}/#{key}")
        .with(
          body: content,
          headers: {
            "Accesskey" => api_key,
            "Content-Type" => "application/octet-stream"
          }
        )
        .to_return(status: 201)

      service.upload(key, io)
      expect(stub).to have_been_requested
    end

    it "sends SHA256 hex checksum to Bunny and verifies MD5 locally" do
      md5_checksum = Digest::MD5.base64digest(content)
      sha256_checksum = Digest::SHA256.hexdigest(content).upcase

      stub = stub_request(:put, "#{base_url}/#{key}")
        .with(
          headers: {
            "Accesskey" => api_key,
            "Checksum" => sha256_checksum
          }
        )
        .to_return(status: 201)

      service.upload(key, io, checksum: md5_checksum)
      expect(stub).to have_been_requested
    end

    it "raises IntegrityError when MD5 checksum does not match" do
      stub = stub_request(:put, "#{base_url}/#{key}")
        .to_return(status: 201)

      expect {
        service.upload(key, io, checksum: "wrongchecksum==")
      }.to raise_error(ActiveStorage::IntegrityError)

      # Should not have made the network request
      expect(stub).not_to have_been_requested
    end

    it "accepts a 200 response" do
      stub_request(:put, "#{base_url}/#{key}")
        .to_return(status: 200)

      expect { service.upload(key, io) }.not_to raise_error
    end

    it "raises IntegrityError on 400 response" do
      stub_request(:put, "#{base_url}/#{key}")
        .to_return(status: 400, body: "Bad checksum")

      expect { service.upload(key, io) }.to raise_error(ActiveStorage::IntegrityError)
    end

    it "raises on other error responses" do
      stub_request(:put, "#{base_url}/#{key}")
        .to_return(status: 500, body: "Internal error")

      expect { service.upload(key, io) }.to raise_error(RuntimeError, /upload failed: 500/)
    end
  end

  describe "#download" do
    context "without a block" do
      it "GETs the file and returns the body" do
        stub_request(:get, "#{base_url}/#{key}")
          .with(headers: {"Accesskey" => api_key})
          .to_return(status: 200, body: "file contents")

        expect(service.download(key)).to eq("file contents")
      end

      it "raises FileNotFoundError on 404" do
        stub_request(:get, "#{base_url}/#{key}")
          .to_return(status: 404)

        expect { service.download(key) }.to raise_error(ActiveStorage::FileNotFoundError)
      end

      it "raises on other error responses" do
        stub_request(:get, "#{base_url}/#{key}")
          .to_return(status: 500, body: "Server error")

        expect { service.download(key) }.to raise_error(RuntimeError, /download failed: 500/)
      end
    end

    context "with a block (streaming)" do
      it "yields chunks from the response body" do
        stub_request(:get, "#{base_url}/#{key}")
          .with(headers: {"Accesskey" => api_key})
          .to_return(status: 200, body: "streamed content")

        chunks = []
        service.download(key) { |chunk| chunks << chunk }
        expect(chunks.join).to eq("streamed content")
      end

      it "raises FileNotFoundError on 404" do
        stub_request(:get, "#{base_url}/#{key}")
          .to_return(status: 404)

        expect { service.download(key) { |_chunk| } }.to raise_error(ActiveStorage::FileNotFoundError)
      end
    end
  end

  describe "#download_chunk" do
    let(:range) { 0..99 }

    it "GETs with the Range header and returns the body" do
      stub = stub_request(:get, "#{base_url}/#{key}")
        .with(headers: {
          "Accesskey" => api_key,
          "Range" => "bytes=0-99"
        })
        .to_return(status: 206, body: "partial content")

      expect(service.download_chunk(key, range)).to eq("partial content")
      expect(stub).to have_been_requested
    end

    it "accepts a 200 response (server ignoring range)" do
      stub_request(:get, "#{base_url}/#{key}")
        .with(headers: {"Range" => "bytes=0-99"})
        .to_return(status: 200, body: "full content")

      expect(service.download_chunk(key, range)).to eq("full content")
    end

    it "raises FileNotFoundError on 404" do
      stub_request(:get, "#{base_url}/#{key}")
        .to_return(status: 404)

      expect { service.download_chunk(key, range) }.to raise_error(ActiveStorage::FileNotFoundError)
    end
  end

  describe "#delete" do
    it "sends a DELETE request" do
      stub = stub_request(:delete, "#{base_url}/#{key}")
        .with(headers: {"Accesskey" => api_key})
        .to_return(status: 200)

      service.delete(key)
      expect(stub).to have_been_requested
    end

    it "does not raise on 404 (idempotent delete)" do
      stub_request(:delete, "#{base_url}/#{key}")
        .to_return(status: 404)

      expect { service.delete(key) }.not_to raise_error
    end
  end

  describe "#delete_prefixed" do
    let(:prefix) { "uploads/abc123" }

    it "lists files then deletes each one" do
      listing = [
        {"Path" => "/#{storage_zone}/uploads/abc123/", "ObjectName" => "photo.jpg"},
        {"Path" => "/#{storage_zone}/uploads/abc123/", "ObjectName" => "thumb.jpg"}
      ]

      stub_request(:get, "#{base_url}/#{prefix}/")
        .with(headers: {"Accesskey" => api_key, "Accept" => "application/json"})
        .to_return(status: 200, body: listing.to_json)

      delete_photo = stub_request(:delete, "#{base_url}/uploads/abc123/photo.jpg")
        .to_return(status: 200)
      delete_thumb = stub_request(:delete, "#{base_url}/uploads/abc123/thumb.jpg")
        .to_return(status: 200)

      service.delete_prefixed(prefix)

      expect(delete_photo).to have_been_requested
      expect(delete_thumb).to have_been_requested
    end

    it "handles an empty directory (404 from list)" do
      stub_request(:get, "#{base_url}/#{prefix}/")
        .to_return(status: 404)

      expect { service.delete_prefixed(prefix) }.not_to raise_error
    end

    it "raises on list failure (non-404 error)" do
      stub_request(:get, "#{base_url}/#{prefix}/")
        .to_return(status: 500, body: "Internal error")

      expect { service.delete_prefixed(prefix) }.to raise_error(RuntimeError, /list failed: 500/)
    end
  end

  describe "#exist?" do
    it "returns true when HEAD returns 200" do
      stub_request(:head, "#{base_url}/#{key}")
        .with(headers: {"Accesskey" => api_key})
        .to_return(status: 200)

      expect(service.exist?(key)).to be true
    end

    it "returns false when HEAD returns 404" do
      stub_request(:head, "#{base_url}/#{key}")
        .to_return(status: 404)

      expect(service.exist?(key)).to be false
    end

    it "returns false on other error responses" do
      stub_request(:head, "#{base_url}/#{key}")
        .to_return(status: 500)

      expect(service.exist?(key)).to be false
    end
  end

  describe "#compose" do
    it "downloads source files and uploads the concatenated result" do
      stub_request(:get, "#{base_url}/part1.txt")
        .to_return(status: 200, body: "hello ")
      stub_request(:get, "#{base_url}/part2.txt")
        .to_return(status: 200, body: "world")

      upload_stub = stub_request(:put, "#{base_url}/combined.txt")
        .with(body: "hello world")
        .to_return(status: 201)

      service.compose(["part1.txt", "part2.txt"], "combined.txt")

      expect(upload_stub).to have_been_requested
    end
  end

  describe "#url" do
    context "when public" do
      it "returns the CDN URL" do
        expect(service.url(key)).to eq("#{cdn_host}/#{key}")
      end
    end

    context "when public without cdn_host" do
      let(:service) do
        described_class.new(
          storage_zone: storage_zone,
          api_key: api_key,
          region: region,
          public: true
        )
      end

      it "falls back to the storage URL" do
        expect(service.url(key)).to eq("#{base_url}/#{key}")
      end
    end

    context "when private with cdn_host" do
      let(:service) do
        described_class.new(
          storage_zone: storage_zone,
          api_key: api_key,
          region: region,
          cdn_host: cdn_host,
          public: false
        )
      end

      it "returns the CDN URL" do
        url = service.url(key, expires_in: 300, disposition: :inline,
          filename: ActiveStorage::Filename.new("photo.jpg"),
          content_type: "image/jpeg")
        expect(url).to eq("#{cdn_host}/#{key}")
      end
    end

    context "when private without cdn_host" do
      let(:service) do
        described_class.new(
          storage_zone: storage_zone,
          api_key: api_key,
          region: region,
          public: false
        )
      end

      it "raises NotImplementedError" do
        expect {
          service.url(key, expires_in: 300, disposition: :inline,
            filename: ActiveStorage::Filename.new("photo.jpg"),
            content_type: "image/jpeg")
        }.to raise_error(NotImplementedError, /cdn_host/)
      end
    end
  end

  describe "#url_for_direct_upload" do
    it "raises NotImplementedError (API key cannot be exposed to browsers)" do
      expect {
        service.url_for_direct_upload(key,
          expires_in: 300,
          content_type: "image/jpeg",
          content_length: 1024,
          checksum: "abc123")
      }.to raise_error(NotImplementedError)
    end
  end

  describe "storage host construction" do
    it "uses region prefix when region is provided" do
      stub = stub_request(:head, "https://uk.storage.bunnycdn.com/#{storage_zone}/#{key}")
        .to_return(status: 200)

      service.exist?(key)
      expect(stub).to have_been_requested
    end

    context "without a region" do
      let(:service) do
        described_class.new(
          storage_zone: storage_zone,
          api_key: api_key,
          cdn_host: cdn_host,
          public: true
        )
      end

      it "uses the default storage host" do
        stub = stub_request(:head, "https://storage.bunnycdn.com/#{storage_zone}/#{key}")
          .to_return(status: 200)

        service.exist?(key)
        expect(stub).to have_been_requested
      end
    end
  end
end
