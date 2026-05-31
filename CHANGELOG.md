# Changelog

## 0.1.0 (2026-05-31)

- Initial release
- `BunnyStorageService` using Bunny's native HTTP API (not S3-compatible API, which returns 501 for some regions including UK)
- Supports upload, download, streaming download, chunked download, delete, delete_prefixed, exist?, compose
- CDN URL serving via configurable `cdn_host`
