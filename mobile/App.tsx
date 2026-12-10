import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  ActivityIndicator,
  FlatList,
  Modal,
  SafeAreaView,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  TextInput,
  TouchableOpacity,
  View
} from "react-native";
import { StatusBar } from "expo-status-bar";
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

const COLORS = {
  bg: "#0F1217",
  surface: "#181C24",
  elevated: "#222834",
  border: "rgba(255,255,255,0.09)",
  accent: "#F09E47",
  secondary: "#70A3FA",
  text: "#F3F4F6",
  muted: "#9CA3AF",
  success: "#4DC78F",
  danger: "#EE5C61"
};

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

function VideoModal({
  visible,
  videoUrl,
  startSeconds,
  title,
  artist,
  onSwitchBackToAudio
}: {
  visible: boolean;
  videoUrl: string;
  startSeconds: number;
  title: string;
  artist: string;
  onSwitchBackToAudio: (positionSeconds: number) => void;
}) {
  const player = useVideoPlayer(visible && videoUrl ? videoUrl : null, (p) => {
    p.currentTime = startSeconds;
    p.play();
  });

  return (
    <Modal visible={visible} animationType="slide" presentationStyle="fullScreen">
      <SafeAreaView style={styles.videoModal}>
        <View style={styles.videoHeader}>
          <View style={{ flex: 1 }}>
            <Text style={styles.videoTitle} numberOfLines={1}>
              {title}
            </Text>
            <Text style={styles.mutedText} numberOfLines={1}>
              {artist} · Online HLS Video
            </Text>
          </View>
          <TouchableOpacity
            style={styles.primaryBtnSmall}
            onPress={() => onSwitchBackToAudio(player.currentTime || startSeconds)}
          >
            <Text style={styles.primaryBtnText}>Back to Audio</Text>
          </TouchableOpacity>
        </View>
        <VideoView player={player} style={styles.videoCanvas} nativeControls />
      </SafeAreaView>
    </Modal>
  );
}

export default function App() {
  const [ready, setReady] = useState(false);
  const [session, setSession] = useState<AuthSession | null>(null);
  const [serverUrl, setServerUrl] = useState<string>(APP_BRAND.defaultLanUrl);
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
  const [showLyrics, setShowLyrics] = useState(false);
  const [lyrics, setLyrics] = useState<LyricLine[]>([]);
  const [videoVisible, setVideoVisible] = useState(false);
  const [videoUrl, setVideoUrl] = useState("");
  const [videoStartSec, setVideoStartSec] = useState(0);

  const serverRef = useRef<MusicServer>(new JellyfinMusicServer());
  const dbRef = useRef<LocalDatabase | null>(null);
  const dmRef = useRef<DownloadManager | null>(null);
  const sleepTimerRef = useRef<ReturnType<typeof setInterval> | null>(null);

  const playbackState = usePlaybackState();
  const progress = useProgress(500);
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
        // Already initialized on fast refresh
      }

      const adapter = await createExpoSQLiteAdapter();
      const db = new LocalDatabase(adapter);
      await db.init();
      dbRef.current = db;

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
        setServerUrl(savedSession.serverURL);
        setUsername(savedSession.username);
        if (savedSession.isMock) {
          serverRef.current = new MockMusicServer();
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
            setCurrentTrack(restored[Math.min(snap.currentIndex, restored.length - 1)]);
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

  async function reloadLocal(q: string) {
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
    if (dm) setUsedBytes(await dm.totalDownloadedBytes());
  }

  useEffect(() => {
    if (ready) void reloadLocal(search);
  }, [search, ready]);

  async function handlePing() {
    setConnecting(true);
    setErrorMsg(null);
    setStatusMsg(null);
    try {
      const jf = new JellyfinMusicServer();
      const info = await jf.ping(serverUrl);
      setStatusMsg(`Connected to ${info.serverName} (v${info.version})`);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    } finally {
      setConnecting(false);
    }
  }

  async function handleLoginJellyfin() {
    setConnecting(true);
    setErrorMsg(null);
    try {
      const jf = new JellyfinMusicServer();
      const auth = await jf.login(serverUrl, username, password);
      serverRef.current = jf;
      setSession(auth);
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
      await saveAuthSession(auth);
      await syncNow(auth);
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

  async function resolveTrackUrl(track: Track): Promise<string | null> {
    const local = await dmRef.current?.localUriIfCompleted(track);
    if (local) return local;
    if (!isOnline) return null;
    return serverRef.current.audioURL(track.id);
  }

  async function playTrack(track: Track, list: Track[] = tracks) {
    const startIndex = Math.max(0, list.findIndex((t) => t.id === track.id));
    const resolvedQueue: Array<{ id: string; url: string; title: string; artist: string; album: string; duration: number }> = [];
    for (const item of list) {
      const url = await resolveTrackUrl(item);
      if (url) {
        resolvedQueue.push({
          id: item.id,
          url,
          title: item.title,
          artist: item.artistName,
          album: item.albumTitle,
          duration: item.durationSeconds
        });
      }
    }
    if (resolvedQueue.length === 0) {
      setStatusMsg("Track is not downloaded and device is offline.");
      return;
    }
    const targetIdx = Math.max(0, resolvedQueue.findIndex((x) => x.id === track.id));
    await TrackPlayer.reset();
    await TrackPlayer.add(resolvedQueue);
    await TrackPlayer.skip(targetIdx);
    await TrackPlayer.play();
    setQueue(list);
    setCurrentTrack(track);
    await dbRef.current?.recordTrackPlayed(track.id, Date.now());
    await dbRef.current?.savePlaybackSnapshot({
      queueTrackIds: list.map((t) => t.id),
      currentIndex: startIndex,
      positionSeconds: 0,
      isShuffle: false,
      repeatMode
    });
    void loadLyricsFor(track);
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
    const pos = progress.position || 0;
    await TrackPlayer.pause();
    const url = serverRef.current.videoURL(currentTrack.pairedVideoId, Math.floor(pos * 10_000_000));
    setVideoStartSec(pos);
    setVideoUrl(url);
    setVideoVisible(true);
  }

  async function handleSwitchBackToAudio(positionSec: number) {
    setVideoVisible(false);
    await TrackPlayer.seekTo(positionSec);
    await TrackPlayer.play();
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
    const pl: Playlist = { id, name: trimmed, trackIds: [], keepDownloaded: false, updatedAtMs: now };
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
    try {
      const url = serverRef.current.downloadURL(track.id);
      await dmRef.current.downloadTrack(track, url);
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
    await TrackPlayer.setRepeatMode(
      next === "one" ? RNRepeatMode.Track : next === "all" ? RNRepeatMode.Queue : RNRepeatMode.Off
    );
  }

  const downloadedTracks = useMemo(
    () => tracks.filter((t) => downloads[t.id]?.status === "completed"),
    [tracks, downloads]
  );

  if (!ready) {
    return (
      <SafeAreaView style={styles.center}>
        <StatusBar style="light" />
        <ActivityIndicator color={COLORS.accent} size="large" />
      </SafeAreaView>
    );
  }

  if (!session) {
    return (
      <SafeAreaView style={styles.container}>
        <StatusBar style="light" />
        <ScrollView contentContainerStyle={styles.loginWrap}>
          <Text style={styles.brandTitle}>{APP_BRAND.appName}</Text>
          <Text style={styles.mutedText}>{APP_BRAND.tagline}</Text>

          <View style={styles.card}>
            <Text style={styles.label}>JELLYFIN SERVER</Text>
            <View style={styles.row}>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={serverUrl}
                onChangeText={setServerUrl}
                placeholder={APP_BRAND.defaultLanUrl}
                placeholderTextColor={COLORS.muted}
                autoCapitalize="none"
              />
              <TouchableOpacity style={styles.secondaryBtn} onPress={() => void handlePing()}>
                <Text style={styles.secondaryBtnText}>Ping</Text>
              </TouchableOpacity>
            </View>
            <View style={styles.row}>
              <TouchableOpacity onPress={() => setServerUrl(APP_BRAND.defaultLanUrl)}>
                <Text style={styles.link}>LAN (.22)</Text>
              </TouchableOpacity>
              <Text style={styles.mutedText}> · </Text>
              <TouchableOpacity onPress={() => setServerUrl(APP_BRAND.defaultTailscaleUrl)}>
                <Text style={styles.link}>Tailscale (.107)</Text>
              </TouchableOpacity>
            </View>

            <Text style={styles.label}>USERNAME</Text>
            <TextInput
              style={styles.input}
              value={username}
              onChangeText={setUsername}
              placeholder="Jellyfin user"
              placeholderTextColor={COLORS.muted}
              autoCapitalize="none"
            />

            <Text style={styles.label}>PASSWORD</Text>
            <TextInput
              style={styles.input}
              value={password}
              onChangeText={setPassword}
              placeholder="Password"
              placeholderTextColor={COLORS.muted}
              secureTextEntry
            />

            {statusMsg ? <Text style={styles.successText}>{statusMsg}</Text> : null}
            {errorMsg ? <Text style={styles.errorText}>{errorMsg}</Text> : null}

            <TouchableOpacity
              style={styles.primaryBtn}
              disabled={connecting || !username.trim()}
              onPress={() => void handleLoginJellyfin()}
            >
              <Text style={styles.primaryBtnText}>
                {connecting ? "Connecting…" : "Sign In to Jellyfin"}
              </Text>
            </TouchableOpacity>

            <TouchableOpacity style={styles.secondaryBtnFull} onPress={() => void handleLoginMock()}>
              <Text style={styles.secondaryBtnText}>Open Demo Library (Mock Server)</Text>
            </TouchableOpacity>
          </View>
        </ScrollView>
      </SafeAreaView>
    );
  }

  const canPlayVideo = isOnline && Boolean(currentTrack?.pairedVideoId);

  return (
    <SafeAreaView style={styles.container}>
      <StatusBar style="light" />

      <View style={styles.header}>
        <Text style={styles.headerTitle}>{APP_BRAND.appName}</Text>
        <View style={styles.row}>
          {outboxCount > 0 ? (
            <Text style={styles.badge}>{outboxCount} queued</Text>
          ) : null}
          <TouchableOpacity
            style={[styles.pill, !isOnline && { backgroundColor: COLORS.danger }]}
            onPress={() => {
              const nextOnline = !isOnline;
              setIsOnline(nextOnline);
              if (serverRef.current instanceof MockMusicServer) {
                serverRef.current.setSimulatedOffline(!nextOnline);
              }
              if (nextOnline) void syncNow();
            }}
          >
            <Text style={styles.pillText}>{isOnline ? "Online" : "Offline"}</Text>
          </TouchableOpacity>
        </View>
      </View>

      <View style={styles.searchWrap}>
        <TextInput
          style={styles.input}
          value={search}
          onChangeText={setSearch}
          placeholder="Search songs, artists, albums (offline)…"
          placeholderTextColor={COLORS.muted}
        />
      </View>

      <View style={styles.tabRow}>
        {(["home", "songs", "albums", "playlists", "downloads", "settings"] as TabId[]).map((t) => (
          <TouchableOpacity
            key={t}
            style={[styles.tabBtn, tab === t && styles.tabBtnActive]}
            onPress={() => setTab(t)}
          >
            <Text style={[styles.tabText, tab === t && styles.tabTextActive]}>
              {t[0].toUpperCase() + t.slice(1)}
            </Text>
          </TouchableOpacity>
        ))}
      </View>

      <View style={{ flex: 1 }}>
        {tab === "settings" ? (
          <ScrollView contentContainerStyle={{ padding: 16, gap: 14 }}>
            <View style={styles.card}>
              <Text style={styles.sectionTitle}>Connection</Text>
              <Text style={styles.mutedText}>Server: {session.serverURL}</Text>
              <Text style={styles.mutedText}>User: {session.username}</Text>
              <Text style={styles.mutedText}>Pending outbox ops: {outboxCount}</Text>
              <TouchableOpacity
                style={styles.secondaryBtnFull}
                disabled={!isOnline || syncing}
                onPress={() => void syncNow()}
              >
                <Text style={styles.secondaryBtnText}>{syncing ? "Syncing…" : "Sync Now"}</Text>
              </TouchableOpacity>
              <TouchableOpacity
                style={[styles.secondaryBtnFull, { borderColor: COLORS.danger }]}
                onPress={async () => {
                  await TrackPlayer.stop();
                  await clearAuthSession();
                  setSession(null);
                }}
              >
                <Text style={[styles.secondaryBtnText, { color: COLORS.danger }]}>Sign Out</Text>
              </TouchableOpacity>
            </View>

            <View style={styles.card}>
              <Text style={styles.sectionTitle}>Storage Cap ({capMB >= 1024 ? `${capMB / 1024} GB` : `${capMB} MB`})</Text>
              <Text style={styles.mutedText}>Used: {fmtBytes(usedBytes)}</Text>
              <View style={[styles.row, { flexWrap: "wrap", marginTop: 8 }]}>
                {[200, 1024, 5120, 10240].map((mb) => (
                  <TouchableOpacity
                    key={mb}
                    style={[styles.pill, capMB === mb && { backgroundColor: COLORS.accent }]}
                    onPress={async () => {
                      setCapMB(mb);
                      await dmRef.current?.setStorageCapBytes(mb * 1024 * 1024);
                      await reloadLocal(search);
                    }}
                  >
                    <Text style={styles.pillText}>{mb >= 1024 ? `${mb / 1024} GB` : `${mb} MB`}</Text>
                  </TouchableOpacity>
                ))}
              </View>
            </View>

            <View style={styles.card}>
              <Text style={styles.sectionTitle}>
                Sleep Timer {sleepRemaining != null ? `(${fmtTime(sleepRemaining)})` : ""}
              </Text>
              <View style={[styles.row, { flexWrap: "wrap", marginTop: 8 }]}>
                {([0, 15, 30, 45, 60, -1] as SleepTimerPreset[]).map((p) => (
                  <TouchableOpacity
                    key={p}
                    style={[styles.pill, sleepPreset === p && { backgroundColor: COLORS.accent }]}
                    onPress={() => applySleepTimer(p)}
                  >
                    <Text style={styles.pillText}>
                      {p === 0 ? "Off" : p === -1 ? "End of track" : `${p}m`}
                    </Text>
                  </TouchableOpacity>
                ))}
              </View>
            </View>
          </ScrollView>
        ) : tab === "playlists" ? (
          <ScrollView contentContainerStyle={{ padding: 16, gap: 12 }}>
            <View style={styles.row}>
              <TextInput
                style={[styles.input, { flex: 1 }]}
                value={newPlaylistName}
                onChangeText={setNewPlaylistName}
                placeholder="New playlist (works offline)…"
                placeholderTextColor={COLORS.muted}
              />
              <TouchableOpacity style={styles.primaryBtnSmall} onPress={() => void handleCreatePlaylist()}>
                <Text style={styles.primaryBtnText}>Create</Text>
              </TouchableOpacity>
            </View>
            {playlists.map((pl) => (
              <View key={pl.id} style={styles.trackRow}>
                <View style={{ flex: 1 }}>
                  <Text style={styles.trackTitle}>{pl.name}</Text>
                  <Text style={styles.mutedText}>{pl.trackIds.length} tracks</Text>
                </View>
                <View style={styles.row}>
                  <Text style={styles.mutedText}>Pin</Text>
                  <Switch
                    value={pl.keepDownloaded}
                    onValueChange={async (v) => {
                      await dbRef.current?.setPlaylistKeepDownloaded(pl.id, v);
                      await reloadLocal(search);
                    }}
                  />
                </View>
              </View>
            ))}
          </ScrollView>
        ) : tab === "albums" ? (
          <FlatList
            data={albums}
            keyExtractor={(a) => a.id}
            contentContainerStyle={{ padding: 16, gap: 10 }}
            renderItem={({ item }) => (
              <View style={styles.trackRow}>
                <View style={{ flex: 1 }}>
                  <Text style={styles.trackTitle}>{item.title}</Text>
                  <Text style={styles.mutedText}>{item.artistName}</Text>
                </View>
                <TouchableOpacity
                  style={styles.primaryBtnSmall}
                  onPress={() => {
                    const list = tracks.filter((t) => t.albumId === item.id);
                    if (list[0]) void playTrack(list[0], list);
                  }}
                >
                  <Text style={styles.primaryBtnText}>Play</Text>
                </TouchableOpacity>
              </View>
            )}
          />
        ) : (
          <FlatList
            data={tab === "downloads" ? downloadedTracks : tracks}
            keyExtractor={(t) => t.id}
            contentContainerStyle={{ padding: 16, gap: 8 }}
            ListEmptyComponent={
              <Text style={[styles.mutedText, { textAlign: "center", marginTop: 24 }]}>
                {tab === "downloads" ? "No downloaded audio yet." : "No tracks found."}
              </Text>
            }
            renderItem={({ item }) => {
              const dl = downloads[item.id];
              const isDl = dl?.status === "completed";
              return (
                <TouchableOpacity style={styles.trackRow} onPress={() => void playTrack(item)}>
                  <View style={{ flex: 1 }}>
                    <Text
                      style={[
                        styles.trackTitle,
                        currentTrack?.id === item.id && { color: COLORS.accent }
                      ]}
                      numberOfLines={1}
                    >
                      {item.title} {item.pairedVideoId ? " [MV]" : ""}
                    </Text>
                    <Text style={styles.mutedText} numberOfLines={1}>
                      {item.artistName} · {item.albumTitle}
                    </Text>
                  </View>
                  <TouchableOpacity onPress={() => void toggleFavorite(item)} style={{ padding: 6 }}>
                    <Text style={{ color: item.isFavorite ? COLORS.danger : COLORS.muted, fontSize: 16 }}>
                      {item.isFavorite ? "♥" : "♡"}
                    </Text>
                  </TouchableOpacity>
                  <TouchableOpacity
                    disabled={!isDl && !isOnline}
                    onPress={() =>
                      isDl
                        ? void dmRef.current?.removeDownload(item.id, item.fileExtension).then(() => reloadLocal(search))
                        : void handleDownloadTrack(item)
                    }
                    style={{ padding: 6 }}
                  >
                    <Text style={{ color: isDl ? COLORS.success : COLORS.text, fontSize: 13 }}>
                      {isDl ? "✓" : "↓"}
                    </Text>
                  </TouchableOpacity>
                </TouchableOpacity>
              );
            }}
          />
        )}
      </View>

      {currentTrack ? (
        <View style={styles.nowPlaying}>
          <View style={{ flex: 1 }}>
            <Text style={styles.trackTitle} numberOfLines={1}>
              {currentTrack.title}
            </Text>
            <Text style={styles.mutedText} numberOfLines={1}>
              {currentTrack.artistName} · {fmtTime(progress.position)} / {fmtTime(progress.duration || currentTrack.durationSeconds)}
            </Text>
          </View>
          <View style={styles.row}>
            <TouchableOpacity
              style={[styles.pill, !canPlayVideo && { opacity: 0.35 }]}
              disabled={!canPlayVideo}
              onPress={() => void handleSwitchToVideo()}
            >
              <Text style={styles.pillText}>Video</Text>
            </TouchableOpacity>
            <TouchableOpacity style={styles.pill} onPress={() => setShowLyrics(true)}>
              <Text style={styles.pillText}>Lyrics</Text>
            </TouchableOpacity>
            <TouchableOpacity style={styles.pill} onPress={() => void cycleRepeat()}>
              <Text style={styles.pillText}>{repeatMode === "one" ? "1" : repeatMode === "all" ? "∞" : "—"}</Text>
            </TouchableOpacity>
            <TouchableOpacity
              style={styles.playBtn}
              onPress={() => (isPlaying ? void TrackPlayer.pause() : void TrackPlayer.play())}
            >
              <Text style={styles.primaryBtnText}>{isPlaying ? "❚❚" : "▶"}</Text>
            </TouchableOpacity>
          </View>
        </View>
      ) : null}

      <Modal visible={showLyrics} animationType="slide" transparent>
        <View style={styles.modalBackdrop}>
          <View style={styles.modalSheet}>
            <View style={styles.rowBetween}>
              <Text style={styles.sectionTitle}>Lyrics</Text>
              <TouchableOpacity onPress={() => setShowLyrics(false)}>
                <Text style={styles.link}>Close</Text>
              </TouchableOpacity>
            </View>
            <ScrollView style={{ marginTop: 12 }}>
              {lyrics.length === 0 ? (
                <Text style={styles.mutedText}>No lyrics cached for this track.</Text>
              ) : (
                lyrics.map((l) => (
                  <Text key={l.id} style={styles.lyricLine}>
                    {l.text}
                  </Text>
                ))
              )}
            </ScrollView>
          </View>
        </View>
      </Modal>

      <VideoModal
        visible={videoVisible}
        videoUrl={videoUrl}
        startSeconds={videoStartSec}
        title={currentTrack?.title ?? ""}
        artist={currentTrack?.artistName ?? ""}
        onSwitchBackToAudio={(sec) => void handleSwitchBackToAudio(sec)}
      />
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: COLORS.bg },
  center: { flex: 1, backgroundColor: COLORS.bg, alignItems: "center", justifyContent: "center" },
  loginWrap: { flexGrow: 1, justifyContent: "center", padding: 24, gap: 12 },
  brandTitle: { color: COLORS.text, fontSize: 32, fontWeight: "700", textAlign: "center" },
  header: { flexDirection: "row", alignItems: "center", justifyContent: "space-between", paddingHorizontal: 16, paddingTop: 10 },
  headerTitle: { color: COLORS.text, fontSize: 22, fontWeight: "700" },
  searchWrap: { paddingHorizontal: 16, paddingVertical: 10 },
  tabRow: { flexDirection: "row", paddingHorizontal: 12, gap: 6, marginBottom: 4 },
  tabBtn: { paddingHorizontal: 10, paddingVertical: 6, borderRadius: 8, backgroundColor: COLORS.surface },
  tabBtnActive: { backgroundColor: COLORS.accent },
  tabText: { color: COLORS.muted, fontSize: 12, fontWeight: "600" },
  tabTextActive: { color: "#111" },
  card: { backgroundColor: COLORS.surface, borderRadius: 14, padding: 16, gap: 10, borderWidth: 1, borderColor: COLORS.border },
  label: { color: COLORS.muted, fontSize: 11, fontWeight: "700", letterSpacing: 1 },
  input: { backgroundColor: COLORS.elevated, color: COLORS.text, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 10, borderWidth: 1, borderColor: COLORS.border },
  row: { flexDirection: "row", alignItems: "center", gap: 8 },
  rowBetween: { flexDirection: "row", alignItems: "center", justifyContent: "space-between" },
  primaryBtn: { backgroundColor: COLORS.accent, borderRadius: 10, paddingVertical: 12, alignItems: "center" },
  primaryBtnSmall: { backgroundColor: COLORS.accent, borderRadius: 8, paddingHorizontal: 12, paddingVertical: 8 },
  primaryBtnText: { color: "#111", fontWeight: "700" },
  secondaryBtn: { backgroundColor: COLORS.elevated, borderRadius: 10, paddingHorizontal: 14, paddingVertical: 10, borderWidth: 1, borderColor: COLORS.border },
  secondaryBtnFull: { backgroundColor: COLORS.elevated, borderRadius: 10, paddingVertical: 11, alignItems: "center", borderWidth: 1, borderColor: COLORS.border },
  secondaryBtnText: { color: COLORS.text, fontWeight: "600" },
  link: { color: COLORS.secondary, fontSize: 13, fontWeight: "600" },
  mutedText: { color: COLORS.muted, fontSize: 12 },
  successText: { color: COLORS.success, fontSize: 12 },
  errorText: { color: COLORS.danger, fontSize: 12 },
  sectionTitle: { color: COLORS.text, fontSize: 16, fontWeight: "700" },
  trackRow: { flexDirection: "row", alignItems: "center", backgroundColor: COLORS.surface, borderRadius: 10, padding: 12, gap: 10, borderWidth: 1, borderColor: COLORS.border },
  trackTitle: { color: COLORS.text, fontSize: 14, fontWeight: "600" },
  badge: { color: COLORS.accent, fontSize: 11, fontWeight: "700" },
  pill: { backgroundColor: COLORS.elevated, borderRadius: 14, paddingHorizontal: 10, paddingVertical: 6 },
  pillText: { color: COLORS.text, fontSize: 12, fontWeight: "600" },
  nowPlaying: { flexDirection: "row", alignItems: "center", gap: 10, padding: 12, backgroundColor: COLORS.surface, borderTopWidth: 1, borderTopColor: COLORS.border },
  playBtn: { backgroundColor: COLORS.accent, width: 36, height: 36, borderRadius: 18, alignItems: "center", justifyContent: "center" },
  modalBackdrop: { flex: 1, backgroundColor: "rgba(0,0,0,0.7)", justifyContent: "flex-end" },
  modalSheet: { backgroundColor: COLORS.surface, borderTopLeftRadius: 18, borderTopRightRadius: 18, padding: 20, maxHeight: "65%" },
  lyricLine: { color: COLORS.text, fontSize: 15, marginBottom: 12, lineHeight: 22 },
  videoModal: { flex: 1, backgroundColor: "#000" },
  videoHeader: { flexDirection: "row", alignItems: "center", gap: 12, padding: 14, backgroundColor: COLORS.surface },
  videoTitle: { color: COLORS.text, fontSize: 16, fontWeight: "700" },
  videoCanvas: { flex: 1 }
});
