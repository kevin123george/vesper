const { withAndroidManifest } = require("@expo/config-plugins");
const brand = require("../config/brand.json");

function withCleartextTraffic(config) {
  return withAndroidManifest(config, (cfg) => {
    const app = cfg.modResults.manifest.application?.[0];
    if (app && app.$) {
      app.$["android:usesCleartextTraffic"] = "true";
    }
    return cfg;
  });
}

const baseConfig = {
  name: brand.appName,
  slug: brand.appName.toLowerCase(),
  version: "1.0.1",
  orientation: "default",
  userInterfaceStyle: "dark",
  backgroundColor: "#090C13",
  newArchEnabled: false,
  android: {
    package: brand.androidPackage,
    versionCode: 2,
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

module.exports = withCleartextTraffic(baseConfig);
