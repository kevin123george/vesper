import type { ExpoConfig } from "expo/config";
import { APP_BRAND } from "./src/config/brand";

const config: ExpoConfig = {
  name: APP_BRAND.appName,
  slug: APP_BRAND.appName.toLowerCase(),
  version: "1.0.0",
  orientation: "portrait",
  userInterfaceStyle: "dark",
  backgroundColor: "#0F1217",
  android: {
    package: APP_BRAND.androidPackage,
    permissions: [
      "INTERNET",
      "ACCESS_NETWORK_STATE",
      "WAKE_LOCK",
      "FOREGROUND_SERVICE",
      "FOREGROUND_SERVICE_MEDIA_PLAYBACK"
    ]
  },
  plugins: ["expo-sqlite", "expo-secure-store", "expo-video"]
};

export default config;
