# frozen_string_literal: true

require_relative "lib/active_storage_bunny/version"

Gem::Specification.new do |spec|
  spec.name = "active_storage-bunny"
  spec.version = ActiveStorageBunny::VERSION
  spec.authors = ["Otaina Limited", "James Inman"]
  spec.email = ["james@otaina.co.uk"]

  spec.summary = "Active Storage service for Bunny Storage"
  spec.description = "An Active Storage backend for Bunny.net Storage, using Bunny's native HTTP API. " \
                     "Works across all Bunny regions including UK, where the S3-compatible API returns 501."
  spec.homepage = "https://github.com/tastybamboo/active_storage-bunny"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"

  spec.files = Dir["lib/**/*", "LICENSE", "README.md", "CHANGELOG.md"].reject { |f| File.directory?(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "activestorage", ">= 7.1"
end
