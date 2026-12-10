/**
 * Single brand configuration constant so renaming the working title is a one-line change.
 * Mirrors `config/brand.json`.
 */
export const APP_BRAND = {
  appName: "Vesper",
  androidPackage: "com.atelierastra.vesper",
  clientVersion: "1.0.0",
  tagline: "Self-hosted music & music videos",
  defaultLanUrl: "http://192.168.0.22:8096",
  defaultTailscaleUrl: "http://100.79.4.107:8096",
  defaultStorageCapMB: 10_240 // 10 GB
} as const;
