# 0004. Keep working title in a single brand config constant

- **Status:** Accepted
- **Date:** 2026-12-11

## Context
"Vesper" is a working title. Renaming the product before public or personal release should be a one-line change rather than a search-and-replace across views, scripts, and strings.

## Decision
Define the working title in `config/brand.json` (`appName`), mirrored by one constant per platform (`AppBrand.appName` in `macos/Sources/Vesper/Config/AppBrand.swift`, `APP_NAME` in `mobile/src/config/brand.ts`, and `APP_NAME` read from `config/brand.json` in `macos/Scripts/build_app.sh`). All UI titles, window headers, Now Playing labels, and settings headers read from that single constant.

## Consequences
- Finalizing the product name requires editing a single constant/config entry.
