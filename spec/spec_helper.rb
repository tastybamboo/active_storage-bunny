# frozen_string_literal: true

require "bundler/setup"
require "openssl"
require "active_support/all"
require "active_storage"

# ActiveStorage::Filename lives in app/models which isn't on the load path outside Rails
$LOAD_PATH.unshift File.join(Gem.loaded_specs["activestorage"].gem_dir, "app", "models")
require "active_storage/filename"

require "active_storage_bunny"

RSpec.configure do |config|
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end
end
