import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ActivityIndicator,
  FlatList,
  Modal,
  Platform,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  TextInput,
  TouchableOpacity,
  useWindowDimensions,
  View
} from "react-native";
import { StatusBar } from "expo-status-bar";
import { SafeAreaProvider, SafeAreaView } from "react-native-safe-area-context";
import { Ionicons } from "@expo/vector-icons";
import TrackPlayer, {
  AppKilledPlaybackBehavior,
  Capability,
  Event,
  RepeatMode as RNRepeatMode,
  State,
  usePlaybackState,
  useProgress
} from "react-native-track-player";
import { useVideoPlayer, VideoView } from "expo-video";
import { APP_BRAND } from "./src/config/brand";
import type { MusicServer } from "./src/server/MusicServer";
import { JellyfinMusicServer } from "./src/server/JellyfinMusicServer";
import { MockMusicServer } from "./src/server/MockMusicServer";
import { LocalDatabase, createExpoSQLiteAdapter } from "./src/storage/localDatabase";
import {
  clearAuthSession,
  loadAuthSession,
  saveAuthSession
} from "./src/storage/credentialStore";
import {
  DownloadManager,
  createExpoDownloadFileSystem
} from "./src/downloads/downloadManager";
import type {
  Album,
  AuthSession,
  DownloadRecord,
  LyricLine,
  Playlist,
  RepeatMode,
  SleepTimerPreset,
  Track
} from "./src/types/models";

type TabId = "home" | "songs" | "albums" | "playlists" | "downloads" | "settings";
type RouteMode = "auto" | "lan" | "tailscale";

/**
 * Atelier Astra — Modern Nocturnal Liquid Glass design tokens
 * Matching Solstice, Meridian, and Cadence.
 */
const THEME = {
  bgDeep: "#07090F",
  bgSurface: "#0E121C",
  bgCard: "#121724",
  bgElevated: "#182032",
  rimTop: "rgba(255, 255, 255, 0.22)",
  rimSubtle: "rgba(255, 255, 255, 0.08)",
  accent: "#FFB45E", // Studio Lamp amber
  accentSoft: "rgba(255, 180, 94, 0.14)",
  accentBorder: "rgba(255, 180, 94, 0.42)",
  cyan: "#3FF2FF", // Holo Cyan
  cyanSoft: "rgba(63, 242, 255, 0.13)",
  mist: "#C4F4FF",
  textPrimary: "#F5F7FC",
  textSecondary: "#9AA5BA",
  textMuted: "#636E84",
  success: "#44D49B",
  successSoft: "rgba(68, 212, 155, 0.14)",
  danger: "#F4606A",
  dangerSoft: "rgba(244, 96, 106, 0.16)"
};

const SERIF = Platform.select({ android: "serif", ios: "Georgia", default: "serif" });
const MONO = Platform.select({ android: "monospace", ios: "Menlo", default: "monospace" });

const ARTWORK_PALETTES: Array<{ bg: string; inner: string; accent: string }> = [
  { bg: "#1B163A", inner: "#2E235C", accent: "#FFB45E" },
  { bg: "#0E2938", inner: "#164359", accent: "#3FF2FF" },
  { bg: "#321426", inner: "#52203E", accent: "#FF8B7B" },
  { bg: "#142042", inner: "#1F356B", accent: "#8CB4FF" },
  { bg: "#2B2010", inner: "#473418", accent: "#FFD07B" }
];

function paletteFor(seed: string) {
  let h = 0;
  for (let i = 0; i < seed.length; i++) h = (h * 31 + seed.charCodeAt(i)) | 0;
  return ARTWORK_PALETTES[Math.abs(h) % ARTWORK_PALETTES.length];
}

function fmtTime(sec: number): string {
  if (!Number.isFinite(sec) || sec < 0) return "0:00";
  const t = Math.floor(sec);
  return `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`;
}

function fmtBytes(bytes: number): string {
  if (bytes >= 1024 ** 3) return `${(bytes / 1024 ** 3).toFixed(2)} GB`;
  if (bytes >= 1024 ** 2) return `${(bytes / 1024 ** 2).toFixed(1)} MB`;
  return `${Math.max(0, Math.round(bytes / 1024))} KB`;
}

function AtelierMark({ size = 30 }: { size?: number }) {
  return (
    <View
      style={{
        width: size,
        height: size,
        borderRadius: size * 0.26,
        backgroundColor: "#0A0F1A",
        borderWidth: 1,
        borderColor: "rgba(196, 244, 255, 0.28)",
        borderTopColor: "rgba(255, 180, 94, 0.55)",
        alignItems: "center",
        justifyContent: "center"
      }}
    >
      <Text
        style={{
          color: THEME.mist,
          fontSize: size * 0.42,
          fontWeight: "800",
          letterSpacing: -0.6
        }}
      >
        A<Text style={{ color: THEME.cyan }}>a</Text>
      </Text>
    </View>
  );
}

/**
 * Clean, crisp horological vinyl-glass artwork tile (zero messy overlapping blobs).
 */
const ArtworkTile = React.memo(function ArtworkTile({
  seed,
  size = 46,
  radius = 12,
  horology = false
}: {
  seed: string;
  size?: number;
  radius?: number;
  horology?: boolean;
}) {
  const p = paletteFor(seed);
  return (
    <View
      style={{
        width: size,
        height: size,
        borderRadius: radius,
        backgroundColor: p.bg,
        borderWidth: 1,
        borderColor: "rgba(255,255,255,0.14)",
        borderTopColor: "rgba(255,255,255,0.32)",
        alignItems: "center",
        justifyContent: "center",
        overflow: "hidden"
      }}
    >
      <View
        style={{
          width: size * 0.78,
          height: size * 0.78,
          borderRadius: size * 0.39,
          backgroundColor: p.inner,
          borderWidth: 1,
          borderColor: "rgba(255,255,255,0.10)",
          alignItems: "center",
          justifyContent: "center"
        }}
      >
        {horology ? (
          <View
            style={{
              width: size * 0.52,
              height: size * 0.52,
              borderRadius: size * 0.26,
              borderWidth: 1,
              borderColor: `${p.accent}55`,
              alignItems: "center",
              justifyContent: "center"
            }}
          >
            <Ionicons name="musical-notes" size={Math.max(16, size * 0.24)} color={p.accent} />
          </View>
        ) : (
          <Ionicons name="musical-note" size={Math.max(15, size * 0.36)} color={p.accent} />
        )}
      </View>
    </View>
  );
});

/**
 * Isolated progress bar leaf component so 500ms playback ticks NEVER re-render the library lists.
 */
const PlaybackProgressBar = React.memo(function PlaybackProgressBar({
  fallbackDuration,
  layout = "inline"
}: {
  fallbackDuration: number;
  layout?: "inline" | "stacked";
}) {
  const progress = useProgress(500);
  const dur = Math.max(1, progress.duration || fallbackDuration || 1);
  const pct = Math.min(100, Math.max(0, ((progress.position || 0) / dur) * 100));

  if (layout === "stacked") {
    return (
      <View style={{ width: "100%", gap: 6 }}>
        <View style={styles.progressTrack}>
          <View style={[styles.progressFill, { width: `${Math.max(2, pct)}%` }]} />
        </View>
        <View style={styles.rowBetween}>
          <Text style={styles.microDim}>{fmtTime(progress.position)}</Text>
          <Text style={styles.microDim}>{fmtTime(progress.duration || fallbackDuration || 0)}</Text>
        </View>
      </View>
    );
  }

  return (
    <View style={[styles.row, { width: "100%", maxWidth: 420 }]}>
      <Text style={styles.microDim}>{fmtTime(progress.position)}</Text>
      <View style={[styles.progressTrack, { flex: 1 }]}>
        <View style={[styles.progressFill, { width: `${Math.max(2, pct)}%` }]} />
      </View>
      <Text style={styles.microDim}>{fmtTime(progress.duration || fallbackDuration || 0)}</Text>
    </View>
  );
});

const MemoTrackRow = React.memo(function MemoTrackRow({
  item,
  index,
  isCur,
  isDl,
  isTablet,
  isOnline,
  onPlay,
  onToggleFavorite,
  onDownloadOrRemove
}: {
  item: Track;
  index: number;
  isCur: boolean;
  isDl: boolean;
  isTablet: boolean;
  isOnline: boolean;
  onPlay: (track: Track) => void;
  onToggleFavorite: (track: Track) => void;
  onDownloadOrRemove: (track: Track, isDl: boolean) => void;
}) {
  return (
    <TouchableOpacity
      style={[styles.trackRow, isCur && styles.trackRowActive]}
      onPress={() => onPlay(item)}
    >
      {isTablet ? (
        <View style={{ width: 24, alignItems: "center" }}>
          {isCur ? (
            <Ionicons name="stats-chart" size={14} color={THEME.accent} />
          ) : (
            <Text style={styles.trackNum}>{String(index + 1).padStart(2, "0")}</Text>
          )}
        </View>
      ) : null}

      <ArtworkTile seed={item.albumTitle} size={44} radius={10} />

      <View style={{ flex: 1, gap: 2 }}>
        <View style={[styles.row, { gap: 6 }]}>
          <Text style={[styles.trackTitle, isCur && { color: THEME.accent }]} numberOfLines={1}>
            {item.title}
          </Text>
          {item.pairedVideoId ? (
            <View style={styles.mvBadge}>
              <Text style={styles.mvBadgeText}>MV</Text>
            </View>
          ) : null}
          {isDl ? <Ionicons name="checkmark-circle" size={14} color={THEME.success} /> : null}
        </View>
        <Text style={styles.mutedText} numberOfLines={1}>
          {item.artistName} · {item.albumTitle}
        </Text>
      </View>

      <TouchableOpacity onPress={() => onToggleFavorite(item)} style={styles.iconHit}>
        <Ionicons
          name={item.isFavorite ? "heart" : "heart-outline"}
          size={19}
          color={item.isFavorite ? THEME.danger : THEME.textSecondary}
        />
      </TouchableOpacity>
      <TouchableOpacity
        disabled={!isDl && !isOnline}
        onPress={() => onDownloadOrRemove(item, isDl)}
        style={[styles.iconHit, !isDl && !isOnline && { opacity: 0.3 }]}
      >
        <Ionicons
          name={isDl ? "trash-outline" : "arrow-down-circle-outline"}
          size={19}
          color={isDl ? THEME.textMuted : THEME.textSecondary}
        />
      </TouchableOpacity>
      {isTablet ? <Text style={styles.durationText}>{fmtTime(item.durationSeconds)}</Text> : null}
    </TouchableOpacity>
  );
});

function VideoModal({
  visible,
  videoUrl,
  headers,
  startSeconds,
  title,
  artist,
  onSwitchBackToAudio
}: {
  visible: boolean;
  videoUrl: string;
  headers?: Record<string, string>;
  startSeconds: number;
  title: string;
  artist: string;
  onSwitchBackToAudio: (positionSeconds: number) => void;
}) {
  const source = visible && videoUrl ? { uri: videoUrl, headers } : null;
  const player = useVideoPlayer(source, (p) => {
    p.currentTime = startSeconds;
    p.play();
  });

  return (
    <Modal visible={visible} animationType="slide" presentationStyle="fullScreen">
      <SafeAreaView style={styles.videoModal} edges={["top", "bottom", "left", "right"]}>
        <View style={styles.videoHeader}>
          <ArtworkTile seed={title} size={38} radius={10} />
          <View style={{ flex: 1 }}>
            <Text style={styles.videoTitle} numberOfLines={1}>
              {title}
            </Text>
            <Text style={styles.mutedText} numberOfLines={1}>
              {artist} · Online HLS Video
            </Text>
          </View>
          <TouchableOpacity
            style={styles.amberPillBtn}
            onPress={() => onSwitchBackToAudio(player.currentTime || startSeconds)}
          >
            <Ionicons name="headset" size={14} color="#07090F" />
            <Text style={styles.amberBtnText}>Audio</Text>
          </TouchableOpacity>
        </View>
        <VideoView player={player} style={styles.videoCanvas} nativeControls />
      </SafeAreaView>
    </Modal>
  );
}

function VesperAppContent() {
  const { width } = useWindowDimensions();
  const isTablet = width >= 720;
  const isWideTablet = width >= 1040;

  const [ready, setReady] = useState(false);
  const [session, setSession] = useState<AuthSession | null>(null);
  const [lanUrl, setLanUrl] = useState<string>(APP_BRAND.defaultLanUrl);
  const [tailscaleUrl, setTailscaleUrl] = useState<string>(APP_BRAND.defaultTailscaleUrl);
  const [routeMode, setRouteMode] = useState<RouteMode>("auto");
  const [activeRouteLabel, setActiveRouteLabel] = useState("LAN");
  const [lanStatus, setLanStatus] = useState("Not tested");
  const [tsStatus, setTsStatus] = useState("Not tested");
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [connecting, setConnecting] = useState(false);

  const [tab, setTab] = useState<TabId>("home");
  const [search, setSearch] = useState("");
  const [isOnline, setIsOnline] = useState(true);
  const [syncing, setSyncing] = useState(false);
  const [outboxCount, setOutboxCount] = useState(0);

  const [tracks, setTracks] = useState<Track[]>([]);
  const [albums, setAlbums] = useState<Album[]>([]);
  const [playlists, setPlaylists] = useState<Playlist[]>([]);
  const [downloads, setDownloads] = useState<Record<string, DownloadRecord>>({});
  const [usedBytes, setUsedBytes] = useState(0);
  const [capMB, setCapMB] = useState<number>(APP_BRAND.defaultStorageCapMB);
  const [newPlaylistName, setNewPlaylistName] = useState("");

  const [currentTrack, setCurrentTrack] = useState<Track | null>(null);
  const [queue, setQueue] = useState<Track[]>([]);
  const [repeatMode, setRepeatMode] = useState<RepeatMode>("off");
  const [sleepPreset, setSleepPreset] = useState<SleepTimerPreset>(0);
  const [sleepRemaining, setSleepRemaining] = useState<number | null>(null);
  const [inspectorMode, setInspectorMode] = useState<"none" | "lyrics" | "queue">("lyrics");
  const [showFullPlayer, setShowFullPlayer] = useState(false);
  const [lyrics, setLyrics] = useState<LyricLine[]>([]);
  const [videoVisible, setVideoVisible] = useState(false);
  const [videoUrl, setVideoUrl] = useState("");
  const [videoStartSec, setVideoStartSec] = useState(0);

  const serverRef = useRef<MusicServer>(new JellyfinMusicServer());
  const dbRef = useRef<LocalDatabase | null>(null);
  const dmRef = useRef<DownloadManager | null>(null);
  const sleepTimerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const playRequestIdRef = useRef(0);

  const playbackState = usePlaybackState();
  const isPlaying = playbackState.state === State.Playing;

  useEffect(() => {
    void (async () => {
      try {
        await TrackPlayer.setupPlayer({ autoHandleInterruptions: true });
        await TrackPlayer.updateOptions({
          android: {
            appKilledPlaybackBehavior: AppKilledPlaybackBehavior.ContinuePlayback
          },
          capabilities: [
            Capability.Play,
            Capability.Pause,
            Capability.SkipToNext,
            Capability.SkipToPrevious,
            Capability.SeekTo,
            Capability.Stop
          ],
          compactCapabilities: [Capability.Play, Capability.Pause, Capability.SkipToNext]
        });
      } catch {
        // Already initialized
      }

      const adapter = await createExpoSQLiteAdapter();
      const db = new LocalDatabase(adapter);
      await db.init();
      dbRef.current = db;

      const savedLan = await db.getKV("lan_server_url");
      if (savedLan) setLanUrl(savedLan);
      const savedTs = await db.getKV("tailscale_server_url");
      if (savedTs) setTailscaleUrl(savedTs);
      const savedMode = (await db.getKV("connection_route_mode")) as RouteMode | null;
      if (savedMode === "auto" || savedMode === "lan" || savedMode === "tailscale") {
        setRouteMode(savedMode);
      }

      const fs = await createExpoDownloadFileSystem();
      const savedCap = await db.getKV("storage_cap_bytes");
      const capBytes = savedCap ? Number(savedCap) : APP_BRAND.defaultStorageCapMB * 1024 * 1024;
      setCapMB(Math.max(50, Math.round(capBytes / (1024 * 1024))));

      const dm = new DownloadManager(fs, db, capBytes);
      dm.setProgressHandler((rec) => {
        setDownloads((prev) => ({ ...prev, [rec.trackId]: rec }));
        void dm.totalDownloadedBytes().then(setUsedBytes);
      });
      dmRef.current = dm;

      await reloadLocal("");
      const savedSession = await loadAuthSession();
      if (savedSession) {
        setSession(savedSession);
        setUsername(savedSession.username);
        if (savedSession.isMock) {
          serverRef.current = new MockMusicServer();
          setActiveRouteLabel("Mock");
        } else {
          setActiveRouteLabel(savedSession.serverURL === (savedTs ?? tailscaleUrl) ? "Tailscale" : "LAN");
        }
        serverRef.current.restoreSession(savedSession);
        const snap = await db.loadPlaybackSnapshot();
        if (snap && snap.queueTrackIds.length > 0) {
          const all = await db.fetchTracks("");
          const byId = new Map(all.map((t) => [t.id, t]));
          const restored = snap.queueTrackIds
            .map((id) => byId.get(id))
            .filter((t): t is Track => Boolean(t));
          if (restored.length > 0) {
            setQueue(restored);
            const cur = restored[Math.min(snap.currentIndex, restored.length - 1)];
            setCurrentTrack(cur);
            void loadLyricsFor(cur);
          }
        }
      }
      setReady(true);
    })();
  }, []);

  useEffect(() => {
    const sub = TrackPlayer.addEventListener(Event.PlaybackActiveTrackChanged, async (evt) => {
      if (evt.track?.id && dbRef.current) {
        const all = await dbRef.current.fetchTracks("");
        const found = all.find((t) => t.id === evt.track?.id);
        if (found) {
          setCurrentTrack(found);
          await dbRef.current.recordTrackPlayed(found.id, Date.now());
        }
      }
      if (sleepPreset === -1 && evt.lastTrack) {
        await TrackPlayer.pause();
        setSleepPreset(0);
      }
    });
    return () => sub.remove();
  }, [sleepPreset]);

  async function saveNetworkConfig(modeOverride?: RouteMode) {
    const m = modeOverride ?? routeMode;
    await dbRef.current?.setKV("lan_server_url", lanUrl.trim());
    await dbRef.current?.setKV("tailscale_server_url", tailscaleUrl.trim());
    await dbRef.current?.setKV("connection_route_mode", m);
  }

  async function resolvePreferredURL(): Promise<{ url: string; label: string }> {
    const jf = new JellyfinMusicServer();
    if (routeMode === "lan") return { url: lanUrl.trim(), label: "LAN" };
    if (routeMode === "tailscale") return { url: tailscaleUrl.trim(), label: "Tailscale" };
    try {
      await jf.ping(lanUrl.trim());
      setLanStatus("Reachable");
      return { url: lanUrl.trim(), label: "LAN" };
    } catch {
      setLanStatus("Unreachable");
    }
    try {
      await jf.ping(tailscaleUrl.trim());
      setTsStatus("Reachable");
      return { url: tailscaleUrl.trim(), label: "Tailscale" };
    } catch {
      setTsStatus("Unreachable");
      return { url: lanUrl.trim(), label: "LAN" };
    }
  }

  async function testBothRoutes() {
    await saveNetworkConfig();
    setConnecting(true);
    setErrorMsg(null);
    setStatusMsg(null);
    setLanStatus("Testing…");
    setTsStatus("Testing…");
    const jf = new JellyfinMusicServer();
    let best: { url: string; label: string; name: string } | null = null;
    try {
      const info = await jf.ping(lanUrl.trim());
      setLanStatus(`Reachable (${info.version})`);
      best = { url: lanUrl.trim(), label: "LAN", name: info.serverName };
    } catch {
      setLanStatus("Unreachable");
    }
    try {
      const info = await jf.ping(tailscaleUrl.trim());
      setTsStatus(`Reachable (${info.version})`);
      if (!best || routeMode === "tailscale") {
        best = { url: tailscaleUrl.trim(), label: "Tailscale", name: info.serverName };
      }
    } catch {
      setTsStatus("Unreachable");
    }
    if (best) {
      setActiveRouteLabel(best.label);
      setStatusMsg(`Active route: ${best.label} · ${best.name}`);
    } else {
      setErrorMsg("Neither LAN nor Tailscale server responded on :8096.");
    }
    setConnecting(false);
  }

  async function reloadLocal(q: string, scanDisk = true) {
    const db = dbRef.current;
    const dm = dmRef.current;
    if (!db) return;
    const [tList, aList, pList, dList, outbox] = await Promise.all([
      db.fetchTracks(q),
      db.fetchAlbums(),
      db.fetchPlaylists(),
      db.fetchDownloads(),
      db.fetchOutbox()
    ]);
    setTracks(tList);
    setAlbums(aList);
    setPlaylists(pList);
    setDownloads(Object.fromEntries(dList.map((d) => [d.trackId, d])));
    setOutboxCount(outbox.length);
    if (scanDisk && dm) setUsedBytes(await dm.totalDownloadedBytes());
  }

  useEffect(() => {
    if (!ready) return;
    const t = setTimeout(() => {
      void reloadLocal(search, false);
    }, search.length === 0 ? 0 : 180);
    return () => clearTimeout(t);
  }, [search, ready]);

  async function handleLoginJellyfin() {
    await saveNetworkConfig();
    setConnecting(true);
    setErrorMsg(null);
    try {
      const target = await resolvePreferredURL();
      const jf = new JellyfinMusicServer();
      const auth = await jf.login(target.url, username, password);
      await dbRef.current?.clearLibraryData();
      setCurrentTrack(null);
      setQueue([]);
      serverRef.current = jf;
      setSession(auth);
      setActiveRouteLabel(target.label);
      await saveAuthSession(auth);
      setPassword("");
      await syncNow(auth);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    } finally {
      setConnecting(false);
    }
  }

  async function handleLoginMock() {
    setConnecting(true);
    setErrorMsg(null);
    try {
      const mock = new MockMusicServer();
      const auth = await mock.login("mock://local", "astra", "demo");
      serverRef.current = mock;
      setSession(auth);
      setActiveRouteLabel("Mock");
      await saveAuthSession(auth);
      await syncNow(auth);
      const snap = await mock.library();
      if (snap.tracks[0]) {
        setCurrentTrack(snap.tracks[0]);
        setQueue(snap.tracks);
        const lyr = await mock.lyrics(snap.tracks[0].id);
        setLyrics(lyr);
        if (lyr.length > 0) await dbRef.current?.saveLyrics(snap.tracks[0].id, lyr);
      }
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    } finally {
      setConnecting(false);
    }
  }

  async function syncNow(activeSession: AuthSession | null = session) {
    if (!isOnline || !activeSession || !dbRef.current) return;
    setSyncing(true);
    try {
      const pending = await dbRef.current.fetchOutbox();
      const res = await serverRef.current.sync(pending);
      await dbRef.current.removeOutbox(res.appliedOperationIds);
      await dbRef.current.mergeSnapshot(res.snapshot);
      await reloadLocal(search);
    } catch (e) {
      setStatusMsg(e instanceof Error ? e.message : "Sync failed");
    } finally {
      setSyncing(false);
    }
  }

  function resolveTrackUrlFast(track: Track): string | null {
    const dl = downloads[track.id];
    if (dl?.status === "completed" && dl.localUri) return dl.localUri;
    if (!isOnline) return null;
    return serverRef.current.audioURL(track.id);
  }

  async function playTrack(track: Track, list: Track[] = tracks) {
    const reqId = ++playRequestIdRef.current;
    const startIndex = Math.max(0, list.findIndex((t) => t.id === track.id));
    setQueue(list);
    setCurrentTrack(track);
    void loadLyricsFor(track);
    void dbRef.current?.recordTrackPlayed(track.id, Date.now());
    void dbRef.current?.savePlaybackSnapshot({
      queueTrackIds: list.slice(Math.max(0, startIndex - 5), startIndex + 50).map((t) => t.id),
      currentIndex: Math.min(startIndex, 5),
      positionSeconds: 0,
      isShuffle: false,
      repeatMode
    });
    if (session?.isMock) return;

    const authHeaders = serverRef.current.mediaHTTPHeaders?.() ?? {};
    const firstUrl = resolveTrackUrlFast(track);
    if (!firstUrl) {
      setStatusMsg("Track is not downloaded and device is offline.");
      return;
    }

    const toPlayerItem = (item: Track, url: string) => ({
      id: item.id,
      url,
      title: item.title,
      artist: item.artistName,
      album: item.albumTitle,
      duration: item.durationSeconds,
      headers: url.startsWith("http") ? authHeaders : undefined
    });

    // Start the tapped track immediately (<200ms) without blocking on 500+ tracks
    try {
      await TrackPlayer.reset();
      if (reqId !== playRequestIdRef.current) return;
      await TrackPlayer.add([toPlayerItem(track, firstUrl)]);
      await TrackPlayer.play();
    } catch (e) {
      setStatusMsg(e instanceof Error ? e.message : "Could not start playback.");
      return;
    }

    // Queue next 30 tracks asynchronously in the background for gapless playback
    const upcoming = list
      .slice(startIndex + 1, startIndex + 31)
      .map((item) => {
        const url = resolveTrackUrlFast(item);
        return url ? toPlayerItem(item, url) : null;
      })
      .filter((x): x is NonNullable<typeof x> => x !== null);
    if (upcoming.length > 0 && reqId === playRequestIdRef.current) {
      void TrackPlayer.add(upcoming).catch(() => {});
    }
  }

  async function loadLyricsFor(track: Track) {
    const cached = await dbRef.current?.fetchLyrics(track.id);
    if (cached && cached.length > 0) {
      setLyrics(cached);
      return;
    }
    if (!isOnline) {
      setLyrics([]);
      return;
    }
    const fetched = await serverRef.current.lyrics(track.id).catch(() => []);
    setLyrics(fetched);
    if (fetched.length > 0) await dbRef.current?.saveLyrics(track.id, fetched);
  }

  async function handleSwitchToVideo() {
    if (!isOnline || !currentTrack?.pairedVideoId) return;
    let pos = 0;
    try {
      const prog = await TrackPlayer.getProgress();
      pos = prog.position || 0;
      await TrackPlayer.pause();
    } catch {}
    const url = serverRef.current.videoURL(
      currentTrack.pairedVideoId,
      Math.floor(pos * 10_000_000)
    );
    setVideoStartSec(pos);
    setVideoUrl(url);
    setVideoVisible(true);
  }

  async function handleSwitchBackToAudio(positionSec: number) {
    setVideoVisible(false);
    try {
      await TrackPlayer.seekTo(positionSec);
      await TrackPlayer.play();
    } catch {}
  }

  async function toggleFavorite(track: Track) {
    if (!dbRef.current) return;
    const next = !track.isFavorite;
    const now = Date.now();
    await dbRef.current.setTrackFavorite(track.id, next, now);
    await dbRef.current.enqueueOutbox({
      id: `op-${now}-${Math.random().toString(36).slice(2, 7)}`,
      type: "setFavorite",
      entityId: track.id,
      payloadJSON: JSON.stringify({ isFavorite: next }),
      updatedAtMs: now
    });
    await reloadLocal(search);
    if (isOnline) void syncNow();
  }

  async function handleCreatePlaylist() {
    const trimmed = newPlaylistName.trim();
    if (!trimmed || !dbRef.current) return;
    const now = Date.now();
    const id = `pl-local-${now}`;
    const pl: Playlist = {
      id,
      name: trimmed,
      trackIds: [],
      keepDownloaded: false,
      updatedAtMs: now
    };
    await dbRef.current.upsertPlaylist(pl);
    await dbRef.current.enqueueOutbox({
      id: `op-${now}`,
      type: "createPlaylist",
      entityId: id,
      payloadJSON: JSON.stringify({ name: trimmed, trackIds: [] }),
      updatedAtMs: now
    });
    setNewPlaylistName("");
    await reloadLocal(search);
    if (isOnline) void syncNow();
  }

  async function handleDownloadTrack(track: Track) {
    if (!isOnline || !dmRef.current) return;
    if (session?.isMock && dbRef.current) {
      const rec: DownloadRecord = {
        trackId: track.id,
        status: "completed",
        localUri: `mock://${track.id}.${track.fileExtension}`,
        bytesDownloaded: track.sizeBytes || 3_500_000,
        totalBytes: track.sizeBytes || 3_500_000,
        updatedAtMs: Date.now()
      };
      await dbRef.current.upsertDownload(rec);
      setUsedBytes((prev) => prev + rec.totalBytes);
      await reloadLocal(search);
      return;
    }
    try {
      const url = serverRef.current.downloadURL(track.id);
      const headers = serverRef.current.mediaHTTPHeaders?.() ?? {};
      await dmRef.current.downloadTrack(track, url, { headers });
      await reloadLocal(search);
    } catch (e) {
      setStatusMsg(e instanceof Error ? e.message : "Download failed");
    }
  }

  function applySleepTimer(preset: SleepTimerPreset) {
    if (sleepTimerRef.current) clearInterval(sleepTimerRef.current);
    sleepTimerRef.current = null;
    setSleepPreset(preset);
    if (preset <= 0) {
      setSleepRemaining(null);
      return;
    }
    let rem = preset * 60;
    setSleepRemaining(rem);
    sleepTimerRef.current = setInterval(() => {
      rem -= 1;
      setSleepRemaining(rem);
      if (rem <= 0) {
        if (sleepTimerRef.current) clearInterval(sleepTimerRef.current);
        void TrackPlayer.pause();
        setSleepPreset(0);
        setSleepRemaining(null);
      }
    }, 1000);
  }

  async function cycleRepeat() {
    const next: RepeatMode = repeatMode === "off" ? "all" : repeatMode === "all" ? "one" : "off";
    setRepeatMode(next);
    try {
      await TrackPlayer.setRepeatMode(
        next === "one" ? RNRepeatMode.Track : next === "all" ? RNRepeatMode.Queue : RNRepeatMode.Off
      );
    } catch {}
  }

  const downloadedTracks = useMemo(
    () => tracks.filter((t) => downloads[t.id]?.status === "completed"),
    [tracks, downloads]
  );
  const tracksByAlbumId = useMemo(() => {
    const map: Record<string, Track[]> = {};
    for (const t of tracks) {
      if (t.albumId) {
        if (!map[t.albumId]) map[t.albumId] = [];
        map[t.albumId].push(t);
      }
    }
    return map;
  }, [tracks]);
  const mvCount = useMemo(() => tracks.filter((t) => Boolean(t.pairedVideoId)).length, [tracks]);
  const capBytes = capMB * 1024 * 1024;
  const usageRatio = capBytes > 0 ? Math.min(1, usedBytes / capBytes) : 0;

  const handleRowDownloadOrRemove = useCallback(
    (item: Track, isDl: boolean) => {
      if (isDl) {
        void dmRef.current?.removeDownload(item.id, item.fileExtension).then(() => reloadLocal(search));
      } else {
        void handleDownloadTrack(item);
      }
    },
    [search, isOnline, session]
  );

  if (!ready) {
    return (
      <SafeAreaView style={styles.center} edges={["top", "bottom"]}>
        <StatusBar style="light" />
        <ActivityIndicator color={THEME.accent} size="large" />
      </SafeAreaView>
    );
  }

  // MARK: - Login Studio (LAN + Tailscale Auto-Failover)

  if (!session) {
    return (
      <SafeAreaView style={styles.container} edges={["top", "bottom", "left", "right"]}>
        <StatusBar style="light" />
        <ScrollView contentContainerStyle={styles.loginWrap}>
          <View style={styles.loginBrandBlock}>
            <AtelierMark size={60} />
            <Text style={styles.brandSerif}>{APP_BRAND.appName}</Text>
            <Text style={styles.whisperCue}>{APP_BRAND.tagline.toUpperCase()}</Text>
          </View>

          <View style={[styles.glassCard, { width: "100%", maxWidth: 460, padding: 22 }]}>
            <View style={styles.rowBetween}>
              <Text style={styles.microLabel}>NETWORK ROUTE (LAN & TAILSCALE)</Text>
              <TouchableOpacity style={styles.miniGlassBtn} onPress={() => void testBothRoutes()}>
                <Text style={styles.miniGlassBtnText}>Test Both</Text>
              </TouchableOpacity>
            </View>

            <View style={styles.segmentedRow}>
              {(
                [
                  { id: "auto", label: "Auto (LAN → TS)" },
                  { id: "lan", label: "LAN Only" },
                  { id: "tailscale", label: "Tailscale" }
                ] as Array<{ id: RouteMode; label: string }>
              ).map((m) => (
                <TouchableOpacity
                  key={m.id}
                  style={[styles.segBtn, routeMode === m.id && styles.segBtnActive]}
                  onPress={() => {
                    setRouteMode(m.id);
                    void saveNetworkConfig(m.id);
                  }}
                >
                  <Text style={[styles.segText, routeMode === m.id && styles.segTextActive]}>
                    {m.label}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>

            <View style={styles.endpointRow}>
              <Text style={[styles.endpointTag, { color: THEME.accent }]}>LAN</Text>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={lanUrl}
                onChangeText={setLanUrl}
                placeholder={APP_BRAND.defaultLanUrl}
                placeholderTextColor={THEME.textMuted}
                autoCapitalize="none"
              />
            </View>
            <View style={styles.endpointRow}>
              <Text style={[styles.endpointTag, { color: THEME.cyan }]}>Tailscale</Text>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={tailscaleUrl}
                onChangeText={setTailscaleUrl}
                placeholder={APP_BRAND.defaultTailscaleUrl}
                placeholderTextColor={THEME.textMuted}
                autoCapitalize="none"
              />
            </View>

            <Text style={styles.microLabel}>USERNAME</Text>
            <TextInput
              style={styles.input}
              value={username}
              onChangeText={setUsername}
              placeholder="Jellyfin username"
              placeholderTextColor={THEME.textMuted}
              autoCapitalize="none"
            />

            <Text style={styles.microLabel}>PASSWORD</Text>
            <TextInput
              style={styles.input}
              value={password}
              onChangeText={setPassword}
              placeholder="Password"
              placeholderTextColor={THEME.textMuted}
              secureTextEntry
            />

            {statusMsg ? <Text style={styles.successText}>{statusMsg}</Text> : null}
            {errorMsg ? <Text style={styles.errorText}>{errorMsg}</Text> : null}

            <TouchableOpacity
              style={[styles.amberBtn, (!username.trim() || connecting) && { opacity: 0.5 }]}
              disabled={connecting || !username.trim()}
              onPress={() => void handleLoginJellyfin()}
            >
              <Text style={styles.amberBtnText}>
                {connecting ? "Connecting…" : "Sign In to Jellyfin"}
              </Text>
            </TouchableOpacity>

            <View style={styles.hairline} />

            <TouchableOpacity style={styles.glassBtnFull} onPress={() => void handleLoginMock()}>
              <Ionicons name="sparkles" size={15} color={THEME.accent} />
              <Text style={styles.glassBtnText}>Open Demo Library (Mock Server)</Text>
            </TouchableOpacity>
          </View>

          <Text style={styles.footerCredit}>
            {APP_BRAND.appName.toUpperCase()} 1.0 · BY ATELIER ASTRA · {isTablet ? "TABLET STUDIO" : "MOBILE"}
          </Text>
        </ScrollView>
      </SafeAreaView>
    );
  }

  const spotlight = currentTrack ?? tracks[0] ?? null;
  const canPlayVideo = isOnline && Boolean(currentTrack?.pairedVideoId);

  const navItems: Array<{
    id: TabId;
    label: string;
    icon: keyof typeof Ionicons.glyphMap;
    activeIcon: keyof typeof Ionicons.glyphMap;
    badge?: string;
  }> = [
    { id: "home", label: "Home", icon: "home-outline", activeIcon: "home" },
    { id: "songs", label: "Songs", icon: "musical-notes-outline", activeIcon: "musical-notes", badge: String(tracks.length) },
    { id: "albums", label: "Albums", icon: "disc-outline", activeIcon: "disc", badge: String(albums.length) },
    { id: "playlists", label: "Playlists", icon: "list-outline", activeIcon: "list", badge: String(playlists.length) },
    { id: "downloads", label: "Offline", icon: "cloud-download-outline", activeIcon: "cloud-download", badge: String(downloadedTracks.length) },
    { id: "settings", label: "Settings", icon: "settings-outline", activeIcon: "settings" }
  ];

  // MARK: - Modern Track Row & Album Card

  function renderTrackRow(item: Track, index: number, list: Track[]) {
    return (
      <MemoTrackRow
        key={item.id}
        item={item}
        index={index}
        isCur={currentTrack?.id === item.id}
        isDl={downloads[item.id]?.status === "completed"}
        isTablet={isTablet}
        isOnline={isOnline}
        onPlay={(t) => void playTrack(t, list)}
        onToggleFavorite={(t) => void toggleFavorite(t)}
        onDownloadOrRemove={handleRowDownloadOrRemove}
      />
    );
  }

  function renderAlbumCard(album: Album, cardWidth?: number) {
    const albumTracks = tracksByAlbumId[album.id] ?? [];
    const tileSize = cardWidth ? Math.max(118, cardWidth - 24) : 138;
    return (
      <View key={album.id} style={[styles.albumCard, { width: cardWidth ?? 162 }]}>
        <View style={{ position: "relative" }}>
          <ArtworkTile seed={album.title} size={tileSize} radius={14} horology />
          <TouchableOpacity
            style={styles.albumPlayFab}
            onPress={() => {
              if (albumTracks[0]) void playTrack(albumTracks[0], albumTracks);
            }}
          >
            <Ionicons name="play" size={15} color="#07090F" style={{ marginLeft: 2 }} />
          </TouchableOpacity>
        </View>
        <Text style={styles.albumTitle} numberOfLines={1}>
          {album.title}
        </Text>
        <Text style={styles.mutedText} numberOfLines={1}>
          {album.artistName}
          {album.year ? ` · ${album.year}` : ""}
        </Text>
        <View style={[styles.rowBetween, { marginTop: 4 }]}>
          <Text style={styles.microDim}>{albumTracks.length} tracks</Text>
          <TouchableOpacity
            style={styles.row}
            onPress={async () => {
              await dbRef.current?.setAlbumPinned(album.id, !album.isPinned);
              await reloadLocal(search);
            }}
          >
            <Ionicons
              name={album.isPinned ? "pin" : "pin-outline"}
              size={13}
              color={album.isPinned ? THEME.accent : THEME.textMuted}
            />
          </TouchableOpacity>
        </View>
      </View>
    );
  }

  function renderMainScroll() {
    if (tab === "settings") {
      return (
        <ScrollView contentContainerStyle={styles.scrollBody}>
          <Text style={styles.pageTitle}>Settings</Text>

          <View style={styles.glassCard}>
            <View style={styles.rowBetween}>
              <Text style={styles.microLabel}>LOCAL LAN & TAILSCALE</Text>
              <View style={styles.routeBadge}>
                <Text style={styles.routeBadgeText}>Active: {activeRouteLabel}</Text>
              </View>
            </View>
            <View style={styles.segmentedRow}>
              {(
                [
                  { id: "auto", label: "Auto (LAN → TS)" },
                  { id: "lan", label: "LAN Only" },
                  { id: "tailscale", label: "Tailscale" }
                ] as Array<{ id: RouteMode; label: string }>
              ).map((m) => (
                <TouchableOpacity
                  key={m.id}
                  style={[styles.segBtn, routeMode === m.id && styles.segBtnActive]}
                  onPress={() => {
                    setRouteMode(m.id);
                    void saveNetworkConfig(m.id);
                  }}
                >
                  <Text style={[styles.segText, routeMode === m.id && styles.segTextActive]}>
                    {m.label}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>
            <View style={styles.endpointRow}>
              <Text style={[styles.endpointTag, { color: THEME.accent }]}>LAN</Text>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={lanUrl}
                onChangeText={setLanUrl}
                autoCapitalize="none"
              />
            </View>
            <Text style={styles.microDim}>LAN status: {lanStatus}</Text>
            <View style={styles.endpointRow}>
              <Text style={[styles.endpointTag, { color: THEME.cyan }]}>Tailscale</Text>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={tailscaleUrl}
                onChangeText={setTailscaleUrl}
                autoCapitalize="none"
              />
            </View>
            <Text style={styles.microDim}>Tailscale status: {tsStatus}</Text>
            <View style={[styles.row, { marginTop: 4 }]}>
              <TouchableOpacity
                style={[styles.glassBtn, { flex: 1, justifyContent: "center" }]}
                onPress={() => void saveNetworkConfig()}
              >
                <Text style={styles.glassBtnText}>Save</Text>
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.amberPillBtn, { flex: 1, justifyContent: "center" }]}
                onPress={() => void testBothRoutes()}
              >
                <Text style={styles.amberBtnText}>Test LAN & Tailscale</Text>
              </TouchableOpacity>
            </View>
          </View>

          <View style={styles.glassCard}>
            <Text style={styles.microLabel}>ACCOUNT & SYNC</Text>
            <View style={styles.rowBetween}>
              <Text style={styles.mutedText}>User</Text>
              <Text style={styles.bodyText}>{session?.username}</Text>
            </View>
            <View style={styles.rowBetween}>
              <Text style={styles.mutedText}>Pending Outbox</Text>
              <Text style={styles.monoText}>{outboxCount} ops</Text>
            </View>
            <View style={[styles.row, { marginTop: 6 }]}>
              <TouchableOpacity
                style={[styles.glassBtnFull, { flex: 1 }]}
                disabled={!isOnline || syncing}
                onPress={() => void syncNow()}
              >
                <Ionicons name="sync" size={14} color={THEME.textPrimary} />
                <Text style={styles.glassBtnText}>{syncing ? "Syncing…" : "Sync Now"}</Text>
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.glassBtnFull, { flex: 1, borderColor: THEME.danger }]}
                onPress={async () => {
                  try {
                    await TrackPlayer.stop();
                  } catch {}
                  await clearAuthSession();
                  setSession(null);
                }}
              >
                <Ionicons name="log-out-outline" size={15} color={THEME.danger} />
                <Text style={[styles.glassBtnText, { color: THEME.danger }]}>Sign Out</Text>
              </TouchableOpacity>
            </View>
          </View>

          <View style={styles.glassCard}>
            <Text style={styles.microLabel}>
              OFFLINE STORAGE CAP ({capMB >= 1024 ? `${capMB / 1024} GB` : `${capMB} MB`})
            </Text>
            <Text style={styles.mutedText}>
              Used: {fmtBytes(usedBytes)} · LRU eviction protects favourites, pins & keep-downloaded playlists.
            </Text>
            <View style={[styles.row, { flexWrap: "wrap", marginTop: 4 }]}>
              {[200, 1024, 5120, 10240].map((mb) => (
                <TouchableOpacity
                  key={mb}
                  style={[styles.chipBtn, capMB === mb && styles.chipBtnActive]}
                  onPress={async () => {
                    setCapMB(mb);
                    await dmRef.current?.setStorageCapBytes(mb * 1024 * 1024);
                    await reloadLocal(search);
                  }}
                >
                  <Text style={[styles.chipText, capMB === mb && styles.chipTextActive]}>
                    {mb >= 1024 ? `${mb / 1024} GB` : `${mb} MB`}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>
          </View>

          <View style={styles.glassCard}>
            <Text style={styles.microLabel}>
              SLEEP TIMER {sleepRemaining != null ? `· ${fmtTime(sleepRemaining)}` : ""}
            </Text>
            <View style={[styles.row, { flexWrap: "wrap", marginTop: 4 }]}>
              {([0, 15, 30, 45, 60, -1] as SleepTimerPreset[]).map((p) => (
                <TouchableOpacity
                  key={p}
                  style={[styles.chipBtn, sleepPreset === p && styles.chipBtnActive]}
                  onPress={() => applySleepTimer(p)}
                >
                  <Text style={[styles.chipText, sleepPreset === p && styles.chipTextActive]}>
                    {p === 0 ? "Off" : p === -1 ? "End of track" : `${p}m`}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>
          </View>
        </ScrollView>
      );
    }

    if (tab === "playlists") {
      return (
        <ScrollView contentContainerStyle={styles.scrollBody}>
          <Text style={styles.pageTitle}>Playlists</Text>
          <View style={styles.row}>
            <TextInput
              style={[styles.input, { flex: 1 }]}
              value={newPlaylistName}
              onChangeText={setNewPlaylistName}
              placeholder="New playlist (syncs when back online)…"
              placeholderTextColor={THEME.textMuted}
            />
            <TouchableOpacity style={styles.amberPillBtn} onPress={() => void handleCreatePlaylist()}>
              <Ionicons name="add" size={16} color="#07090F" />
              <Text style={styles.amberBtnText}>Create</Text>
            </TouchableOpacity>
          </View>
          {playlists.map((pl) => (
            <View key={pl.id} style={styles.trackRow}>
              <ArtworkTile seed={pl.name} size={46} radius={10} />
              <View style={{ flex: 1 }}>
                <Text style={styles.trackTitle}>{pl.name}</Text>
                <Text style={styles.mutedText}>
                  {pl.trackIds.length} tracks · {pl.keepDownloaded ? "Pinned offline" : "Stream on demand"}
                </Text>
              </View>
              <View style={styles.row}>
                <Text style={styles.microDim}>Keep Offline</Text>
                <Switch
                  value={pl.keepDownloaded}
                  trackColor={{ false: "#252D40", true: THEME.accentSoft }}
                  thumbColor={pl.keepDownloaded ? THEME.accent : "#8C96AA"}
                  onValueChange={async (v) => {
                    await dbRef.current?.setPlaylistKeepDownloaded(pl.id, v);
                    await reloadLocal(search);
                  }}
                />
              </View>
            </View>
          ))}
        </ScrollView>
      );
    }

    if (tab === "albums") {
      const cols = isWideTablet ? 4 : isTablet ? 3 : 2;
      const cardW = isTablet ? 186 : Math.max(150, Math.floor((width - 44) / 2));
      return (
        <FlatList
          key={`albums-cols-${cols}`}
          data={albums}
          numColumns={cols}
          keyExtractor={(item) => item.id}
          contentContainerStyle={styles.scrollBody}
          columnWrapperStyle={{ gap: 12 }}
          initialNumToRender={10}
          maxToRenderPerBatch={10}
          windowSize={5}
          removeClippedSubviews
          ListHeaderComponent={<Text style={styles.pageTitle}>Albums ({albums.length})</Text>}
          renderItem={({ item }) => renderAlbumCard(item, cardW)}
        />
      );
    }

    if (tab === "downloads") {
      return (
        <FlatList
          data={downloadedTracks}
          keyExtractor={(item) => item.id}
          contentContainerStyle={styles.scrollBody}
          initialNumToRender={14}
          maxToRenderPerBatch={12}
          windowSize={5}
          removeClippedSubviews
          ListHeaderComponent={
            <View style={{ gap: 12 }}>
              <View style={styles.rowBetween}>
                <Text style={styles.pageTitle}>Offline Audio</Text>
                <Text style={styles.monoText}>
                  {fmtBytes(usedBytes)} / {capMB >= 1024 ? `${(capMB / 1024).toFixed(1)} GB` : `${capMB} MB`}
                </Text>
              </View>
              <View style={styles.glassCard}>
                <View style={styles.progressTrack}>
                  <View style={[styles.progressFill, { width: `${Math.max(4, usageRatio * 100)}%` }]} />
                </View>
                <Text style={styles.mutedText}>
                  {downloadedTracks.length} downloaded tracks ready for airplane mode. Pinned favourites & playlists are never evicted.
                </Text>
              </View>
            </View>
          }
          ListEmptyComponent={
            <Text style={[styles.mutedText, { marginTop: 18 }]}>
              Tap the download icon on any track to save original audio offline.
            </Text>
          }
          renderItem={({ item, index }) => renderTrackRow(item, index, downloadedTracks)}
        />
      );
    }

    if (tab === "songs") {
      return (
        <FlatList
          data={tracks}
          keyExtractor={(item) => item.id}
          contentContainerStyle={styles.scrollBody}
          initialNumToRender={14}
          maxToRenderPerBatch={12}
          windowSize={5}
          removeClippedSubviews
          ListHeaderComponent={
            <Text style={styles.pageTitle}>
              {search.trim() ? `Results for "${search.trim()}" (${tracks.length})` : `All Songs (${tracks.length})`}
            </Text>
          }
          renderItem={({ item, index }) => renderTrackRow(item, index, tracks)}
        />
      );
    }

    // Home Studio View (lightweight preview so opening Home is instant even with 500+ tracks)
    const homeAlbums = albums.slice(0, 10);
    const homeTracks = tracks.slice(0, 20);
    return (
      <ScrollView contentContainerStyle={styles.scrollBody}>
        {spotlight ? (
          <View style={styles.heroCard}>
            <View style={styles.heroRow}>
              <ArtworkTile
                seed={spotlight.albumTitle}
                size={isTablet ? 118 : 86}
                radius={16}
                horology
              />
              <View style={{ flex: 1, gap: 6 }}>
                <View style={[styles.row, { flexWrap: "wrap" }]}>
                  <Text style={styles.whisperAccent}>
                    {currentTrack?.id === spotlight.id ? "NOW SPINNING" : "FEATURED"}
                  </Text>
                  {spotlight.pairedVideoId ? (
                    <View style={styles.mvBadge}>
                      <Text style={styles.mvBadgeText}>4K VIDEO</Text>
                    </View>
                  ) : null}
                  {downloads[spotlight.id]?.status === "completed" ? (
                    <View style={styles.offlineBadge}>
                      <Text style={styles.offlineBadgeText}>OFFLINE</Text>
                    </View>
                  ) : null}
                </View>

                <Text style={styles.heroTitle} numberOfLines={2}>
                  {spotlight.title}
                </Text>
                <Text style={styles.mutedText} numberOfLines={1}>
                  {spotlight.artistName} · {spotlight.albumTitle}
                </Text>

                <View style={[styles.row, { marginTop: 4, flexWrap: "wrap" }]}>
                  <TouchableOpacity
                    style={styles.amberPillBtn}
                    onPress={() => void playTrack(spotlight, tracks)}
                  >
                    <Ionicons name="play" size={14} color="#07090F" />
                    <Text style={styles.amberBtnText}>Play Now</Text>
                  </TouchableOpacity>
                  <TouchableOpacity
                    style={[
                      styles.glassBtn,
                      (!isOnline || !spotlight.pairedVideoId) && { opacity: 0.35 }
                    ]}
                    disabled={!isOnline || !spotlight.pairedVideoId}
                    onPress={async () => {
                      await playTrack(spotlight, tracks);
                      await handleSwitchToVideo();
                    }}
                  >
                    <Ionicons name="tv-outline" size={14} color={THEME.textPrimary} />
                    <Text style={styles.glassBtnText}>Watch Video</Text>
                  </TouchableOpacity>
                </View>
              </View>

              {isWideTablet ? (
                <View style={styles.heroStats}>
                  <View style={styles.statBox}>
                    <Text style={styles.statNum}>{tracks.length}</Text>
                    <Text style={styles.microDim}>TRACKS</Text>
                  </View>
                  <View style={styles.statBox}>
                    <Text style={styles.statNum}>{mvCount}</Text>
                    <Text style={styles.microDim}>VIDEOS</Text>
                  </View>
                  <View style={styles.statBox}>
                    <Text style={styles.statNum}>{downloadedTracks.length}</Text>
                    <Text style={styles.microDim}>OFFLINE</Text>
                  </View>
                </View>
              ) : null}
            </View>
          </View>
        ) : null}

        {homeAlbums.length > 0 ? (
          <>
            <View style={styles.sectionHeader}>
              <Text style={styles.sectionSerif}>Albums</Text>
              <TouchableOpacity onPress={() => setTab("albums")}>
                <Text style={{ color: THEME.accent, fontSize: 12, fontWeight: "700" }}>
                  {albums.length > homeAlbums.length ? `See All ${albums.length} →` : `${albums.length} collections`}
                </Text>
              </TouchableOpacity>
            </View>

            <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 12 }}>
              {homeAlbums.map((al) => renderAlbumCard(al))}
            </ScrollView>
          </>
        ) : null}

        <View style={[styles.sectionHeader, { marginTop: 6 }]}>
          <Text style={styles.sectionSerif}>Tracks</Text>
          <TouchableOpacity onPress={() => setTab("songs")}>
            <Text style={{ color: THEME.accent, fontSize: 12, fontWeight: "700" }}>
              {tracks.length > homeTracks.length ? `See All ${tracks.length} →` : `${tracks.length} songs`}
            </Text>
          </TouchableOpacity>
        </View>
        {homeTracks.map((t, i) => renderTrackRow(t, i, tracks))}
      </ScrollView>
    );
  }

  function renderInspectorPanel() {
    return (
      <View style={styles.inspectorPanel}>
        <View style={styles.rowBetween}>
          <View style={styles.row}>
            <TouchableOpacity
              style={[styles.chipBtn, inspectorMode === "lyrics" && styles.chipBtnActive]}
              onPress={() => setInspectorMode("lyrics")}
            >
              <Text style={[styles.chipText, inspectorMode === "lyrics" && styles.chipTextActive]}>
                Lyrics
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              style={[styles.chipBtn, inspectorMode === "queue" && styles.chipBtnActive]}
              onPress={() => setInspectorMode("queue")}
            >
              <Text style={[styles.chipText, inspectorMode === "queue" && styles.chipTextActive]}>
                Queue ({queue.length})
              </Text>
            </TouchableOpacity>
          </View>
          <TouchableOpacity onPress={() => setInspectorMode("none")}>
            <Ionicons name="close-circle" size={18} color={THEME.textMuted} />
          </TouchableOpacity>
        </View>

        {currentTrack ? (
          <View style={[styles.glassCard, { flexDirection: "row", alignItems: "center", gap: 10, padding: 10 }]}>
            <ArtworkTile seed={currentTrack.albumTitle} size={40} radius={9} />
            <View style={{ flex: 1 }}>
              <Text style={styles.trackTitle} numberOfLines={1}>
                {currentTrack.title}
              </Text>
              <Text style={styles.mutedText} numberOfLines={1}>
                {currentTrack.artistName}
              </Text>
            </View>
          </View>
        ) : null}

        {inspectorMode === "lyrics" ? (
          <ScrollView style={{ flex: 1 }} contentContainerStyle={{ gap: 12, paddingTop: 4 }}>
            {lyrics.length === 0 ? (
              <Text style={styles.mutedText}>No lyrics cached for this track.</Text>
            ) : (
              lyrics.map((l, idx) => (
                <Text
                  key={l.id}
                  style={[
                    styles.lyricLine,
                    idx === 0 && { color: THEME.accent, fontWeight: "700", fontSize: 16 }
                  ]}
                >
                  {l.text}
                </Text>
              ))
            )}
          </ScrollView>
        ) : (
          <FlatList
            style={{ flex: 1 }}
            data={queue}
            keyExtractor={(qTrack, idx) => `${qTrack.id}-${idx}`}
            contentContainerStyle={{ gap: 8, paddingTop: 4 }}
            initialNumToRender={16}
            maxToRenderPerBatch={12}
            windowSize={5}
            renderItem={({ item: qTrack, index: idx }) => {
              const active = qTrack.id === currentTrack?.id;
              return (
                <TouchableOpacity
                  style={[styles.queueRow, active && styles.trackRowActive]}
                  onPress={() => void playTrack(qTrack, queue)}
                >
                  <Text style={[styles.microDim, active && { color: THEME.accent }]}>
                    {String(idx + 1).padStart(2, "0")}
                  </Text>
                  <View style={{ flex: 1 }}>
                    <Text style={[styles.bodyText, active && { color: THEME.accent }]} numberOfLines={1}>
                      {qTrack.title}
                    </Text>
                    <Text style={styles.microDim} numberOfLines={1}>
                      {qTrack.artistName}
                    </Text>
                  </View>
                </TouchableOpacity>
              );
            }}
          />
        )}
      </View>
    );
  }

  return (
    <SafeAreaView style={styles.container} edges={["top", "bottom", "left", "right"]}>
      <StatusBar style="light" />

      {isTablet ? (
        // TABLET STUDIO LAYOUT (width >= 720dp)
        <View style={{ flex: 1 }}>
          <View style={{ flex: 1, flexDirection: "row" }}>
            <View style={styles.tabletSidebar}>
              <View style={[styles.row, { paddingHorizontal: 14, paddingTop: 12, paddingBottom: 16 }]}>
                <AtelierMark size={30} />
                <View>
                  <Text style={styles.sidebarBrand}>{APP_BRAND.appName}</Text>
                  <Text style={styles.microLabel}>BY ATELIER ASTRA</Text>
                </View>
              </View>

              <ScrollView contentContainerStyle={{ paddingHorizontal: 10, gap: 4 }}>
                {navItems.map((n) => {
                  const active = tab === n.id;
                  return (
                    <TouchableOpacity
                      key={n.id}
                      style={[styles.sideNavItem, active && styles.sideNavItemActive]}
                      onPress={() => setTab(n.id)}
                    >
                      <Ionicons
                        name={active ? n.activeIcon : n.icon}
                        size={17}
                        color={active ? THEME.accent : THEME.textSecondary}
                      />
                      <Text
                        style={[
                          styles.sideNavLabel,
                          active && { color: THEME.textPrimary, fontWeight: "700" }
                        ]}
                      >
                        {n.label}
                      </Text>
                      {n.badge ? (
                        <Text style={[styles.microDim, active && { color: THEME.accent }]}>
                          {n.badge}
                        </Text>
                      ) : null}
                    </TouchableOpacity>
                  );
                })}
              </ScrollView>

              <View style={[styles.glassCard, { margin: 10, padding: 12, gap: 8 }]}>
                <View style={styles.rowBetween}>
                  <View style={styles.row}>
                    <View
                      style={{
                        width: 8,
                        height: 8,
                        borderRadius: 4,
                        backgroundColor: isOnline ? THEME.success : THEME.danger
                      }}
                    />
                    <Text style={styles.bodyText}>
                      {isOnline ? activeRouteLabel : "Offline"}
                    </Text>
                  </View>
                  {outboxCount > 0 ? (
                    <Text style={{ color: THEME.accent, fontSize: 11, fontWeight: "700" }}>
                      {outboxCount} queued
                    </Text>
                  ) : null}
                </View>
                <View style={styles.progressTrack}>
                  <View style={[styles.progressFill, { width: `${Math.max(5, usageRatio * 100)}%` }]} />
                </View>
                <Text style={styles.microDim}>
                  {fmtBytes(usedBytes)} / {capMB >= 1024 ? `${(capMB / 1024).toFixed(1)} GB` : `${capMB} MB`}
                </Text>
              </View>
            </View>

            <View style={{ flex: 1 }}>
              <View style={styles.tabletTopBar}>
                <View style={[styles.searchBox, { flex: 1, maxWidth: 420 }]}>
                  <Ionicons name="search" size={16} color={THEME.textMuted} />
                  <TextInput
                    style={styles.searchInput}
                    value={search}
                    onChangeText={setSearch}
                    placeholder="Search songs, artists, albums (works offline)…"
                    placeholderTextColor={THEME.textMuted}
                  />
                </View>
                <View style={styles.row}>
                  <TouchableOpacity
                    style={[
                      styles.statusPill,
                      isOnline ? styles.statusPillOnline : styles.statusPillOffline
                    ]}
                    onPress={() => {
                      const next = !isOnline;
                      setIsOnline(next);
                      if (serverRef.current instanceof MockMusicServer) {
                        serverRef.current.setSimulatedOffline(!next);
                      }
                      if (next) void syncNow();
                    }}
                  >
                    <Ionicons
                      name={isOnline ? "wifi" : "cloud-offline-outline"}
                      size={13}
                      color={isOnline ? THEME.success : THEME.danger}
                    />
                    <Text
                      style={{
                        color: isOnline ? THEME.success : THEME.danger,
                        fontSize: 12,
                        fontWeight: "700"
                      }}
                    >
                      {isOnline ? "Online" : "Offline"}
                    </Text>
                  </TouchableOpacity>

                  <TouchableOpacity
                    style={[styles.glassBtn, !isOnline && { opacity: 0.4 }]}
                    disabled={!isOnline || syncing}
                    onPress={() => void syncNow()}
                  >
                    <Ionicons name="sync" size={14} color={THEME.textPrimary} />
                    <Text style={styles.glassBtnText}>{syncing ? "Syncing…" : "Sync"}</Text>
                  </TouchableOpacity>
                </View>
              </View>
              {renderMainScroll()}
            </View>

            {inspectorMode !== "none" ? renderInspectorPanel() : null}
          </View>

          {/* Wide Floating Glass Transport Dock */}
          <View style={styles.tabletDock}>
            <View style={[styles.row, { width: 220 }]}>
              <ArtworkTile seed={currentTrack?.albumTitle ?? APP_BRAND.appName} size={46} radius={10} />
              <View style={{ flex: 1 }}>
                <Text style={styles.trackTitle} numberOfLines={1}>
                  {currentTrack?.title ?? "Ready to listen"}
                </Text>
                <Text style={styles.mutedText} numberOfLines={1}>
                  {currentTrack?.artistName ?? APP_BRAND.appName}
                </Text>
              </View>
            </View>

            <View style={{ flex: 1, alignItems: "center", gap: 6 }}>
              <View style={[styles.row, { gap: 18 }]}>
                <TouchableOpacity onPress={() => void TrackPlayer.skipToPrevious().catch(() => {})}>
                  <Ionicons name="play-skip-back" size={18} color={THEME.textPrimary} />
                </TouchableOpacity>
                <TouchableOpacity
                  style={styles.playOrb}
                  onPress={() =>
                    isPlaying
                      ? void TrackPlayer.pause().catch(() => {})
                      : void TrackPlayer.play().catch(() => {})
                  }
                >
                  <Ionicons
                    name={isPlaying ? "pause" : "play"}
                    size={18}
                    color="#07090F"
                    style={!isPlaying ? { marginLeft: 2 } : undefined}
                  />
                </TouchableOpacity>
                <TouchableOpacity onPress={() => void TrackPlayer.skipToNext().catch(() => {})}>
                  <Ionicons name="play-skip-forward" size={18} color={THEME.textPrimary} />
                </TouchableOpacity>
                <TouchableOpacity onPress={() => void cycleRepeat()}>
                  <Ionicons
                    name="repeat"
                    size={18}
                    color={repeatMode !== "off" ? THEME.accent : THEME.textSecondary}
                  />
                </TouchableOpacity>
              </View>
              <PlaybackProgressBar
                fallbackDuration={currentTrack?.durationSeconds || 0}
                layout="inline"
              />
            </View>

            <View style={[styles.row, { gap: 8 }]}>
              <TouchableOpacity
                style={[styles.glassBtn, !canPlayVideo && { opacity: 0.35 }]}
                disabled={!canPlayVideo}
                onPress={() => void handleSwitchToVideo()}
              >
                <Ionicons name="tv-outline" size={14} color={THEME.textPrimary} />
                <Text style={styles.glassBtnText}>Video</Text>
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.chipBtn, inspectorMode === "lyrics" && styles.chipBtnActive]}
                onPress={() => setInspectorMode(inspectorMode === "lyrics" ? "none" : "lyrics")}
              >
                <Ionicons
                  name="chatbubble-ellipses-outline"
                  size={15}
                  color={inspectorMode === "lyrics" ? THEME.accent : THEME.textSecondary}
                />
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.chipBtn, inspectorMode === "queue" && styles.chipBtnActive]}
                onPress={() => setInspectorMode(inspectorMode === "queue" ? "none" : "queue")}
              >
                <Ionicons
                  name="list"
                  size={16}
                  color={inspectorMode === "queue" ? THEME.accent : THEME.textSecondary}
                />
              </TouchableOpacity>
            </View>
          </View>
        </View>
      ) : (
        // MODERN PHONE LAYOUT (width < 720dp, clean safe-area insets!)
        <View style={{ flex: 1 }}>
          <View style={styles.phoneHeader}>
            <View style={styles.row}>
              <AtelierMark size={28} />
              <Text style={styles.phoneBrand}>{APP_BRAND.appName}</Text>
            </View>
            <View style={styles.row}>
              {outboxCount > 0 ? (
                <Text style={{ color: THEME.accent, fontSize: 11, fontWeight: "700" }}>
                  {outboxCount} queued
                </Text>
              ) : null}
              <TouchableOpacity
                style={[
                  styles.statusPill,
                  isOnline ? styles.statusPillOnline : styles.statusPillOffline
                ]}
                onPress={() => {
                  const next = !isOnline;
                  setIsOnline(next);
                  if (serverRef.current instanceof MockMusicServer) {
                    serverRef.current.setSimulatedOffline(!next);
                  }
                  if (next) void syncNow();
                }}
              >
                <Ionicons
                  name={isOnline ? "wifi" : "cloud-offline-outline"}
                  size={12}
                  color={isOnline ? THEME.success : THEME.danger}
                />
                <Text
                  style={{
                    color: isOnline ? THEME.success : THEME.danger,
                    fontSize: 11,
                    fontWeight: "700"
                  }}
                >
                  {isOnline ? "Online" : "Offline"}
                </Text>
              </TouchableOpacity>
            </View>
          </View>

          <View style={{ paddingHorizontal: 16, paddingBottom: 8 }}>
            <View style={styles.searchBox}>
              <Ionicons name="search" size={16} color={THEME.textMuted} />
              <TextInput
                style={styles.searchInput}
                value={search}
                onChangeText={setSearch}
                placeholder="Search songs, artists, albums (offline)…"
                placeholderTextColor={THEME.textMuted}
              />
            </View>
          </View>

          <View style={{ flex: 1 }}>{renderMainScroll()}</View>

          {/* Floating Liquid Glass Mini-Player */}
          {currentTrack ? (
            <TouchableOpacity style={styles.phoneMiniPlayer} onPress={() => setShowFullPlayer(true)}>
              <ArtworkTile seed={currentTrack.albumTitle} size={42} radius={10} />
              <View style={{ flex: 1 }}>
                <Text style={styles.trackTitle} numberOfLines={1}>
                  {currentTrack.title}
                </Text>
                <Text style={styles.mutedText} numberOfLines={1}>
                  {currentTrack.artistName}
                </Text>
              </View>
              <TouchableOpacity
                style={[styles.chipBtn, !canPlayVideo && { opacity: 0.35 }]}
                disabled={!canPlayVideo}
                onPress={() => void handleSwitchToVideo()}
              >
                <Ionicons name="tv-outline" size={15} color={THEME.textPrimary} />
              </TouchableOpacity>
              <TouchableOpacity
                style={styles.playOrbSmall}
                onPress={() =>
                  isPlaying
                    ? void TrackPlayer.pause().catch(() => {})
                    : void TrackPlayer.play().catch(() => {})
                }
              >
                <Ionicons
                  name={isPlaying ? "pause" : "play"}
                  size={16}
                  color="#07090F"
                  style={!isPlaying ? { marginLeft: 2 } : undefined}
                />
              </TouchableOpacity>
            </TouchableOpacity>
          ) : null}

          {/* Modern Vector Icon Bottom Bar */}
          <View style={styles.phoneBottomNav}>
            {navItems
              .filter((x) => x.id !== "albums")
              .map((n) => {
                const active = tab === n.id;
                return (
                  <TouchableOpacity
                    key={n.id}
                    style={styles.phoneTabItem}
                    onPress={() => setTab(n.id)}
                  >
                    <Ionicons
                      name={active ? n.activeIcon : n.icon}
                      size={20}
                      color={active ? THEME.accent : THEME.textMuted}
                    />
                    <Text style={[styles.phoneTabLabel, active && { color: THEME.accent }]}>
                      {n.label}
                    </Text>
                  </TouchableOpacity>
                );
              })}
          </View>
        </View>
      )}

      {/* Full-Screen Now Playing Sheet (Phone) */}
      <Modal visible={showFullPlayer} animationType="slide" presentationStyle="pageSheet">
        <SafeAreaView style={styles.container} edges={["top", "bottom"]}>
          <View style={[styles.rowBetween, { padding: 18 }]}>
            <Text style={styles.whisperCue}>NOW PLAYING</Text>
            <TouchableOpacity onPress={() => setShowFullPlayer(false)}>
              <Text style={{ color: THEME.accent, fontWeight: "700" }}>Done</Text>
            </TouchableOpacity>
          </View>
          <ScrollView contentContainerStyle={{ padding: 24, alignItems: "center", gap: 18 }}>
            <ArtworkTile
              seed={currentTrack?.albumTitle ?? APP_BRAND.appName}
              size={240}
              radius={26}
              horology
            />
            <View style={{ alignItems: "center", gap: 4 }}>
              <Text style={styles.heroTitle}>{currentTrack?.title ?? ""}</Text>
              <Text style={styles.mutedText}>
                {currentTrack?.artistName} · {currentTrack?.albumTitle}
              </Text>
            </View>

            <PlaybackProgressBar
              fallbackDuration={currentTrack?.durationSeconds || 0}
              layout="stacked"
            />

            <View style={[styles.row, { gap: 28 }]}>
              <TouchableOpacity onPress={() => void TrackPlayer.skipToPrevious().catch(() => {})}>
                <Ionicons name="play-skip-back" size={26} color={THEME.textPrimary} />
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.playOrb, { width: 58, height: 58, borderRadius: 29 }]}
                onPress={() =>
                  isPlaying
                    ? void TrackPlayer.pause().catch(() => {})
                    : void TrackPlayer.play().catch(() => {})
                }
              >
                <Ionicons
                  name={isPlaying ? "pause" : "play"}
                  size={26}
                  color="#07090F"
                  style={!isPlaying ? { marginLeft: 3 } : undefined}
                />
              </TouchableOpacity>
              <TouchableOpacity onPress={() => void TrackPlayer.skipToNext().catch(() => {})}>
                <Ionicons name="play-skip-forward" size={26} color={THEME.textPrimary} />
              </TouchableOpacity>
            </View>

            <View style={[styles.row, { gap: 10 }]}>
              <TouchableOpacity
                style={[styles.glassBtn, !canPlayVideo && { opacity: 0.35 }]}
                disabled={!canPlayVideo}
                onPress={() => {
                  setShowFullPlayer(false);
                  void handleSwitchToVideo();
                }}
              >
                <Ionicons name="tv-outline" size={15} color={THEME.textPrimary} />
                <Text style={styles.glassBtnText}>Watch Music Video</Text>
              </TouchableOpacity>
              <TouchableOpacity style={styles.glassBtn} onPress={() => void cycleRepeat()}>
                <Ionicons name="repeat" size={15} color={repeatMode !== "off" ? THEME.accent : THEME.textPrimary} />
                <Text style={styles.glassBtnText}>{repeatMode}</Text>
              </TouchableOpacity>
            </View>

            <View style={[styles.glassCard, { width: "100%", marginTop: 8 }]}>
              <Text style={styles.microLabel}>LYRICS</Text>
              {lyrics.length === 0 ? (
                <Text style={styles.mutedText}>No lyrics cached for this track.</Text>
              ) : (
                lyrics.map((l, i) => (
                  <Text
                    key={l.id}
                    style={[styles.lyricLine, i === 0 && { color: THEME.accent, fontWeight: "700" }]}
                  >
                    {l.text}
                  </Text>
                ))
              )}
            </View>
          </ScrollView>
        </SafeAreaView>
      </Modal>

      <VideoModal
        visible={videoVisible}
        videoUrl={videoUrl}
        headers={serverRef.current.mediaHTTPHeaders?.()}
        startSeconds={videoStartSec}
        title={currentTrack?.title ?? ""}
        artist={currentTrack?.artistName ?? ""}
        onSwitchBackToAudio={(sec) => void handleSwitchBackToAudio(sec)}
      />
    </SafeAreaView>
  );
}

export default function App() {
  return (
    <SafeAreaProvider>
      <VesperAppContent />
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: THEME.bgDeep },
  center: { flex: 1, backgroundColor: THEME.bgDeep, alignItems: "center", justifyContent: "center" },
  loginWrap: { flexGrow: 1, justifyContent: "center", alignItems: "center", padding: 22, gap: 20 },
  loginBrandBlock: { alignItems: "center", gap: 8 },
  brandSerif: { color: THEME.textPrimary, fontSize: 34, fontFamily: SERIF, fontWeight: "600" },
  whisperCue: { color: THEME.textSecondary, fontSize: 10.5, letterSpacing: 2.6, fontWeight: "600" },
  whisperAccent: { color: THEME.accent, fontSize: 10, letterSpacing: 2.2, fontWeight: "700" },
  footerCredit: { color: THEME.textMuted, fontSize: 10, letterSpacing: 1.8, marginTop: 4 },

  glassCard: {
    backgroundColor: THEME.bgCard,
    borderRadius: 18,
    padding: 16,
    gap: 10,
    borderWidth: 1,
    borderColor: THEME.rimSubtle,
    borderTopColor: THEME.rimTop
  },
  heroCard: {
    backgroundColor: "#14182A",
    borderRadius: 20,
    padding: 18,
    borderWidth: 1,
    borderColor: "rgba(255, 180, 94, 0.25)",
    borderTopColor: "rgba(255, 255, 255, 0.26)"
  },
  heroRow: { flexDirection: "row", alignItems: "center", gap: 16 },
  heroTitle: { color: THEME.textPrimary, fontSize: 22, fontFamily: SERIF, fontWeight: "600" },
  heroStats: { flexDirection: "row", gap: 14, paddingLeft: 12 },
  statBox: { alignItems: "flex-end" },
  statNum: { color: THEME.textPrimary, fontSize: 18, fontWeight: "700", fontFamily: MONO },

  segmentedRow: {
    flexDirection: "row",
    backgroundColor: "#0A0E17",
    borderRadius: 10,
    padding: 3,
    gap: 4,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  segBtn: { flex: 1, paddingVertical: 7, borderRadius: 8, alignItems: "center" },
  segBtnActive: { backgroundColor: THEME.bgElevated, borderWidth: 1, borderColor: THEME.accentBorder },
  segText: { color: THEME.textSecondary, fontSize: 11.5, fontWeight: "600" },
  segTextActive: { color: THEME.textPrimary },
  endpointRow: { flexDirection: "row", alignItems: "center", gap: 8 },
  endpointTag: { width: 62, fontSize: 11, fontWeight: "700", fontFamily: MONO },
  routeBadge: {
    backgroundColor: THEME.accentSoft,
    paddingHorizontal: 9,
    paddingVertical: 3,
    borderRadius: 99
  },
  routeBadgeText: { color: THEME.accent, fontSize: 10.5, fontWeight: "700", fontFamily: MONO },

  tabletSidebar: {
    width: 228,
    backgroundColor: THEME.bgSurface,
    borderRightWidth: 1,
    borderRightColor: THEME.rimSubtle
  },
  sidebarBrand: { color: THEME.textPrimary, fontSize: 18, fontFamily: SERIF, fontWeight: "600" },
  sideNavItem: {
    flexDirection: "row",
    alignItems: "center",
    gap: 11,
    paddingHorizontal: 12,
    paddingVertical: 10,
    borderRadius: 11
  },
  sideNavItemActive: {
    backgroundColor: THEME.accentSoft,
    borderWidth: 1,
    borderColor: THEME.accentBorder
  },
  sideNavLabel: { color: THEME.textSecondary, fontSize: 13.5, flex: 1 },
  tabletTopBar: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    gap: 12,
    paddingHorizontal: 20,
    paddingVertical: 12,
    borderBottomWidth: 1,
    borderBottomColor: THEME.rimSubtle
  },
  inspectorPanel: {
    width: 278,
    backgroundColor: THEME.bgSurface,
    borderLeftWidth: 1,
    borderLeftColor: THEME.rimSubtle,
    padding: 16,
    gap: 12
  },
  tabletDock: {
    flexDirection: "row",
    alignItems: "center",
    gap: 16,
    marginHorizontal: 12,
    marginBottom: 10,
    marginTop: 4,
    paddingHorizontal: 16,
    paddingVertical: 10,
    backgroundColor: THEME.bgElevated,
    borderRadius: 18,
    borderWidth: 1,
    borderColor: THEME.rimSubtle,
    borderTopColor: THEME.rimTop
  },

  phoneHeader: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    paddingHorizontal: 16,
    paddingTop: 8,
    paddingBottom: 10
  },
  phoneBrand: { color: THEME.textPrimary, fontSize: 22, fontFamily: SERIF, fontWeight: "600" },
  searchBox: {
    flexDirection: "row",
    alignItems: "center",
    gap: 8,
    backgroundColor: THEME.bgSurface,
    borderRadius: 12,
    paddingHorizontal: 12,
    height: 42,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  searchInput: { flex: 1, color: THEME.textPrimary, fontSize: 13.5, paddingVertical: 0 },

  phoneMiniPlayer: {
    flexDirection: "row",
    alignItems: "center",
    gap: 10,
    marginHorizontal: 12,
    marginBottom: 8,
    padding: 10,
    backgroundColor: THEME.bgElevated,
    borderRadius: 16,
    borderWidth: 1,
    borderColor: THEME.rimSubtle,
    borderTopColor: THEME.rimTop
  },
  phoneBottomNav: {
    flexDirection: "row",
    borderTopWidth: 1,
    borderTopColor: THEME.rimSubtle,
    backgroundColor: THEME.bgSurface,
    paddingVertical: 8,
    paddingHorizontal: 6
  },
  phoneTabItem: { flex: 1, alignItems: "center", gap: 3 },
  phoneTabLabel: { color: THEME.textMuted, fontSize: 10.5, fontWeight: "600" },

  scrollBody: { padding: 16, gap: 14, paddingBottom: 28 },
  pageTitle: { color: THEME.textPrimary, fontSize: 26, fontFamily: SERIF, fontWeight: "600" },
  sectionHeader: { flexDirection: "row", alignItems: "baseline", justifyContent: "space-between" },
  sectionSerif: { color: THEME.textPrimary, fontSize: 19, fontFamily: SERIF, fontWeight: "600" },

  albumGrid: { flexDirection: "row", flexWrap: "wrap", gap: 14 },
  albumCard: {
    backgroundColor: THEME.bgCard,
    borderRadius: 16,
    padding: 12,
    gap: 6,
    borderWidth: 1,
    borderColor: THEME.rimSubtle,
    borderTopColor: THEME.rimTop
  },
  albumPlayFab: {
    position: "absolute",
    right: 8,
    bottom: 8,
    width: 34,
    height: 34,
    borderRadius: 17,
    backgroundColor: THEME.accent,
    alignItems: "center",
    justifyContent: "center"
  },
  albumTitle: { color: THEME.textPrimary, fontSize: 14, fontWeight: "700", marginTop: 2 },

  trackRow: {
    flexDirection: "row",
    alignItems: "center",
    backgroundColor: THEME.bgCard,
    borderRadius: 14,
    paddingHorizontal: 12,
    paddingVertical: 10,
    gap: 11,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  trackRowActive: {
    backgroundColor: "rgba(255, 180, 94, 0.11)",
    borderColor: THEME.accentBorder
  },
  queueRow: {
    flexDirection: "row",
    alignItems: "center",
    gap: 10,
    padding: 9,
    borderRadius: 10,
    backgroundColor: THEME.bgCard,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  trackNum: { color: THEME.textMuted, fontSize: 11, fontFamily: MONO },
  trackTitle: { color: THEME.textPrimary, fontSize: 14, fontWeight: "600", flexShrink: 1 },
  durationText: { color: THEME.textSecondary, fontSize: 12, fontFamily: MONO, width: 42, textAlign: "right" },
  iconHit: { padding: 5 },

  mvBadge: { backgroundColor: THEME.cyanSoft, borderRadius: 5, paddingHorizontal: 5, paddingVertical: 1.5 },
  mvBadgeText: { color: THEME.cyan, fontSize: 9, fontWeight: "800", fontFamily: MONO },
  offlineBadge: { backgroundColor: THEME.successSoft, borderRadius: 5, paddingHorizontal: 5, paddingVertical: 1.5 },
  offlineBadgeText: { color: THEME.success, fontSize: 9, fontWeight: "800", fontFamily: MONO },

  row: { flexDirection: "row", alignItems: "center", gap: 7 },
  rowBetween: { flexDirection: "row", alignItems: "center", justifyContent: "space-between" },
  microLabel: { color: THEME.textMuted, fontSize: 10, fontWeight: "700", letterSpacing: 1.5 },
  microDim: { color: THEME.textMuted, fontSize: 11, fontFamily: MONO },
  bodyText: { color: THEME.textPrimary, fontSize: 13.5, fontWeight: "500" },
  monoText: { color: THEME.textSecondary, fontSize: 12, fontFamily: MONO },
  mutedText: { color: THEME.textSecondary, fontSize: 12 },
  successText: { color: THEME.success, fontSize: 12 },
  errorText: { color: THEME.danger, fontSize: 12 },
  hairline: { height: 1, backgroundColor: THEME.rimSubtle, marginVertical: 4 },

  input: {
    backgroundColor: "#0A0E17",
    color: THEME.textPrimary,
    borderRadius: 11,
    paddingHorizontal: 12,
    paddingVertical: 10,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  miniGlassBtn: {
    backgroundColor: "rgba(255,255,255,0.08)",
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: 99,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  miniGlassBtnText: { color: THEME.textPrimary, fontSize: 11, fontWeight: "600" },

  amberBtn: { backgroundColor: THEME.accent, borderRadius: 12, paddingVertical: 13, alignItems: "center" },
  amberPillBtn: {
    flexDirection: "row",
    alignItems: "center",
    gap: 6,
    backgroundColor: THEME.accent,
    borderRadius: 99,
    paddingHorizontal: 14,
    paddingVertical: 8
  },
  amberBtnText: { color: "#07090F", fontWeight: "800", fontSize: 13 },

  glassBtn: {
    flexDirection: "row",
    alignItems: "center",
    gap: 6,
    backgroundColor: "rgba(255,255,255,0.08)",
    borderRadius: 99,
    paddingHorizontal: 13,
    paddingVertical: 8,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  glassBtnFull: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "center",
    gap: 8,
    backgroundColor: "rgba(255,255,255,0.06)",
    borderRadius: 12,
    paddingVertical: 12,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  glassBtnText: { color: THEME.textPrimary, fontWeight: "600", fontSize: 13 },

  statusPill: {
    flexDirection: "row",
    alignItems: "center",
    gap: 5,
    borderRadius: 99,
    paddingHorizontal: 10,
    paddingVertical: 5,
    borderWidth: 1
  },
  statusPillOnline: { backgroundColor: THEME.successSoft, borderColor: "rgba(68,212,155,0.4)" },
  statusPillOffline: { backgroundColor: THEME.dangerSoft, borderColor: "rgba(244,96,106,0.45)" },

  chipBtn: {
    backgroundColor: "rgba(255,255,255,0.07)",
    borderRadius: 99,
    paddingHorizontal: 11,
    paddingVertical: 7,
    borderWidth: 1,
    borderColor: THEME.rimSubtle
  },
  chipBtnActive: { backgroundColor: THEME.accentSoft, borderColor: THEME.accentBorder },
  chipText: { color: THEME.textSecondary, fontSize: 12, fontWeight: "600" },
  chipTextActive: { color: THEME.accent },

  playOrb: {
    width: 40,
    height: 40,
    borderRadius: 20,
    backgroundColor: THEME.accent,
    alignItems: "center",
    justifyContent: "center"
  },
  playOrbSmall: {
    width: 36,
    height: 36,
    borderRadius: 18,
    backgroundColor: THEME.accent,
    alignItems: "center",
    justifyContent: "center"
  },
  progressTrack: { height: 4, borderRadius: 99, backgroundColor: "rgba(255,255,255,0.12)", overflow: "hidden" },
  progressFill: { height: "100%", borderRadius: 99, backgroundColor: THEME.accent },

  lyricLine: { color: THEME.textSecondary, fontSize: 14.5, lineHeight: 22 },
  videoModal: { flex: 1, backgroundColor: "#000" },
  videoHeader: {
    flexDirection: "row",
    alignItems: "center",
    gap: 12,
    padding: 14,
    backgroundColor: THEME.bgSurface
  },
  videoTitle: { color: THEME.textPrimary, fontSize: 16, fontFamily: SERIF, fontWeight: "600" },
  videoCanvas: { flex: 1 }
});
