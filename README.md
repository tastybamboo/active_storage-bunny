# active_storage-bunny

An [Active Storage](https://guides.rubyonrails.org/active_storage_overview.html) service for [Bunny.net Storage](https://bunny.net/storage/), using Bunny's native HTTP API.

> **Why not use the S3-compatible API?** Bunny's S3-compatible endpoint returns `501 Not Implemented` for some regions, including UK (`uk`). This gem uses the native Bunny Storage HTTP API, which works across all regions.

## Installation

Add to your Gemfile:

```ruby
gem "active_storage-bunny", github: "tastybamboo/active_storage-bunny"
```

## Configuration

### 1. Add the service to `config/storage.yml`

```yaml
bunny_storage:
  service: BunnyStorage
  storage_zone: <%= Rails.application.credentials.dig(:bunny, :storage, :zone_name) %>
  api_key: <%= Rails.application.credentials.dig(:bunny, :storage, :password) %>
  region: <%= Rails.application.credentials.dig(:bunny, :storage, :region) %>
  cdn_host: <%= Rails.application.credentials.dig(:bunny, :storage, :cdn_host) %>
  public: true
```

| Option | Required | Description |
|--------|----------|-------------|
| `storage_zone` | Yes | Your Bunny Storage Zone name |
| `api_key` | Yes | The Storage Zone password (shown in Bunny dashboard) |
| `region` | No | Region prefix, e.g. `uk`, `de`, `ny`. Omit for the default EU endpoint |
| `cdn_host` | No | CDN pull zone hostname, e.g. `https://uploads.example.com`. Used for serving files |
| `public` | No | Set `true` to serve files via CDN URL without signed tokens (default: `false`) |

### 2. Set the service in `config/environments/production.rb`

```ruby
config.active_storage.service = :bunny_storage
```

### 3. Add credentials

```bash
bin/rails credentials:edit
```

```yaml
bunny:
  storage:
    zone_name: my-storage-zone
    password: abc123-your-password
    region: uk
    cdn_host: https://uploads.example.com
```

### 4. Handle missing files gracefully (optional)

```ruby
# config/initializers/active_storage_error_handling.rb
Rails.application.config.after_initialize do
  ActiveStorage::BaseController.rescue_from ActiveStorage::FileNotFoundError do
    head :not_found
  end
end
```

## Bunny dashboard setup

1. Create a **Storage Zone** — choose your region (e.g. United Kingdom)
2. Note the **Storage Zone Name** and **Password**
3. Create a **Pull Zone** linked to the Storage Zone for CDN delivery
4. Set a custom hostname on the Pull Zone (e.g. `uploads.example.com`) and point DNS to it

## Limitations

- **No direct uploads** — Bunny Storage requires server-side uploads; `url_for_direct_upload` raises `NotImplementedError`
- **No signed URLs** — files served via CDN are public; configure Bunny's Token Authentication on the Pull Zone if you need access control

## Development

```bash
bundle install
bundle exec rspec
```

## Licence

MIT
