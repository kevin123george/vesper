const brand = require("../config/brand.json");

module.exports = {
  name: brand.appName,
  slug: brand.appName.toLowerCase(),
  version: "1.0.0",
  orientation: "default",
  userInterfaceStyle: "dark",
  backgroundColor: "#090C13",
  newArchEnabled: false,
  android: {
    package: brand.androidPackage,
    adaptiveIcon: {
      backgroundColor: "#090C13"
    },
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
