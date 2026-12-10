import { describe, expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { mkdtempSync, mkdirSync, existsSync, readFileSync, writeFileSync, appendFileSync, renameSync, unlinkSync, readdirSync, statSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { MockMusicServer } from "../src/server/MockMusicServer";
import { LocalDatabase, type SQLiteAdapter } from "../src/storage/localDatabase";
import { DownloadManager, type DownloadFileSystem } from "../src/downloads/downloadManager";
import { MusicServerError } from "../src/types/models";

function createBunSQLiteAdapter(dbPath: string): SQLiteAdapter {
  const db = new Database(dbPath);
  return {
    async execAsync(sql) {
      db.exec(sql);
    },
    async runAsync(sql, params = []) {
      db.query(sql).run(...(params as never[]));
    },
    async getAllAsync<T>(sql: string, params: unknown[] = []) {
      return db.query(sql).all(...(params as never[])) as T[];
    },
    async getFirstAsync<T>(sql: string, params: unknown[] = []) {
      return (db.query(sql).get(...(params as never[])) as T | null) ?? null;
    }
  };
}

function createNodeDownloadFS(dir: string): DownloadFileSystem {
  return {
    baseDir: dir.endsWith("/") ? dir : `${dir}/`,
    async ensureDir() {},
    async getInfo(uri) {
      if (!existsSync(uri)) return { exists: false, size: 0 };
      return { exists: true, size: statSync(uri).size };
    },
    async listFiles() {
      return readdirSync(dir).map((name) => {
        const uri = join(dir, name);
        return { uri, name, size: statSync(uri).size };
      });
    },
    async appendBytes(uri, chunk, overwrite) {
      if (overwrite || !existsSync(uri)) writeFileSync(uri, chunk);
      else appendFileSync(uri, chunk);
    },
    async move(from, to) {
      renameSync(from, to);
    },
    async remove(uri) {
      if (existsSync(uri)) unlinkSync(uri);
    }
  };
}

describe("Vesper Android core (MusicServer, SQLite offline mirror, Range downloads, cap eviction, LWW sync)", () => {
  test("wrong password and unreachable server produce clear errors", async () => {
    const server = new MockMusicServer();
    await expect(server.login("http://192.168.0.22:8096", "astra", "wrong")).rejects.toThrow(
      MusicServerError
    );
    try {
      await server.login("http://192.168.0.22:8096", "astra", "wrong");
    } catch (e) {
      expect((e as MusicServerError).code).toBe("INVALID_CREDENTIALS");
      expect((e as Error).message.toLowerCase()).toContain("password");
    }

    try {
      await server.ping("http://unreachable.local:8096");
      expect(false).toBe(true);
    } catch (e) {
      expect((e as MusicServerError).code).toBe("UNREACHABLE");
      expect((e as Error).message.toLowerCase()).toContain("could not reach");
    }
  });

  test("kill mid-download -> reopen -> Range resume -> exact byte size match", async () => {
    const work = mkdtempSync(join(tmpdir(), "vesper-rn-dl-"));
    const payload = new Uint8Array(256_000);
    for (let i = 0; i < payload.length; i++) payload[i] = i % 251;

    const http = Bun.serve({
      port: 0,
      fetch(req) {
        const range = req.headers.get("range");
        if (range?.startsWith("bytes=")) {
          const start = Number(range.slice(6).split("-")[0]);
          const slice = payload.slice(start);
          return new Response(slice, {
            status: 206,
            headers: {
              "Content-Range": `bytes ${start}-${payload.length - 1}/${payload.length}`,
              "Content-Length": String(slice.length),
              "Accept-Ranges": "bytes"
            }
          });
        }
        return new Response(payload, {
          status: 200,
          headers: { "Content-Length": String(payload.length), "Accept-Ranges": "bytes" }
        });
      }
    });

    try {
      const dbPath = join(work, "vesper.db");
      const db1 = new LocalDatabase(createBunSQLiteAdapter(dbPath));
      await db1.init();
      const server = new MockMusicServer(`http://127.0.0.1:${http.port}`);
      const snap = await server.library();
      snap.tracks[0].sizeBytes = payload.length;
      await db1.mergeSnapshot(snap);

      const fs = createNodeDownloadFS(work);
      const dm1 = new DownloadManager(fs, db1);

      // Kill mid-download at 90 KB
      await expect(
        dm1.downloadTrack(snap.tracks[0], `http://127.0.0.1:${http.port}/download/${snap.tracks[0].id}`, {
          abortAfterBytes: 90_000
        })
      ).rejects.toThrow();

      expect(existsSync(dm1.partUri(snap.tracks[0].id))).toBe(true);
      expect(statSync(dm1.partUri(snap.tracks[0].id)).size).toBe(90_000);

      // Reopen fresh DB + DownloadManager and resume
      const db2 = new LocalDatabase(createBunSQLiteAdapter(dbPath));
      await db2.init();
      const dm2 = new DownloadManager(fs, db2);
      const completed = await dm2.downloadTrack(
        snap.tracks[0],
        `http://127.0.0.1:${http.port}/download/${snap.tracks[0].id}`
      );
      expect(completed.status).toBe("completed");
      expect(completed.bytesDownloaded).toBe(payload.length);
      expect(existsSync(dm2.partUri(snap.tracks[0].id))).toBe(false);
      const finalFile = await dm2.localUriIfCompleted(snap.tracks[0]);
      expect(finalFile).not.toBeNull();
      expect(readFileSync(finalFile!).length).toBe(payload.length);
    } finally {
      http.stop(true);
      rmSync(work, { recursive: true, force: true });
    }
  });

  test("storage cap evicts least-recently-played unpinned track and preserves pinned favourite", async () => {
    const work = mkdtempSync(join(tmpdir(), "vesper-rn-cap-"));
    const chunk = new Uint8Array(600_000); // 600 KB each
    const http = Bun.serve({
      port: 0,
      fetch() {
        return new Response(chunk, { status: 200, headers: { "Content-Length": String(chunk.length) } });
      }
    });

    try {
      const db = new LocalDatabase(createBunSQLiteAdapter(join(work, "vesper.db")));
      await db.init();
      const server = new MockMusicServer(`http://127.0.0.1:${http.port}`);
      const snap = await server.library();
      for (const t of snap.tracks) t.sizeBytes = chunk.length;
      await db.mergeSnapshot(snap);

      // tr-1 is favourite (pinned), oldest played (1000)
      // tr-2 is unpinned, played at 2000 -> MUST be evicted when tr-4 downloads under 1.3 MB cap
      await db.recordTrackPlayed("tr-1", 1000);
      await db.recordTrackPlayed("tr-2", 2000);
      await db.recordTrackPlayed("tr-4", 9000);

      const dlDir = join(work, "downloads");
      mkdirSync(dlDir, { recursive: true });
      const dm = new DownloadManager(createNodeDownloadFS(dlDir), db, 1_300_000);
      const t1 = snap.tracks.find((t) => t.id === "tr-1")!;
      const t2 = snap.tracks.find((t) => t.id === "tr-2")!;
      const t4 = snap.tracks.find((t) => t.id === "tr-4")!;

      await dm.downloadTrack(t1, `http://127.0.0.1:${http.port}/d/1`);
      await dm.downloadTrack(t2, `http://127.0.0.1:${http.port}/d/2`);
      await dm.downloadTrack(t4, `http://127.0.0.1:${http.port}/d/4`);

      expect(await dm.localUriIfCompleted(t1)).not.toBeNull();
      expect(await dm.localUriIfCompleted(t2)).toBeNull();
      expect(await dm.localUriIfCompleted(t4)).not.toBeNull();
      expect(await dm.totalDownloadedBytes()).toBeLessThanOrEqual(1_300_000);
    } finally {
      http.stop(true);
      rmSync(work, { recursive: true, force: true });
    }
  });

  test("offline search and outbox LWW playlist + favourite sync", async () => {
    const work = mkdtempSync(join(tmpdir(), "vesper-rn-sync-"));
    try {
      const db = new LocalDatabase(createBunSQLiteAdapter(join(work, "vesper.db")));
      await db.init();
      const server = new MockMusicServer();
      await db.mergeSnapshot(await server.library());

      // Offline search
      server.setSimulatedOffline(true);
      const hits = await db.fetchTracks("Aasa");
      expect(hits.length).toBe(1);
      expect(hits[0].title).toBe("Aasa Kooda");

      // Offline edits queued to outbox (later timestamp wins)
      await db.enqueueOutbox({
        id: "op-pl",
        type: "createPlaylist",
        entityId: "pl-phone-offline",
        payloadJSON: JSON.stringify({ name: "Phone Offline Mix", trackIds: ["tr-2", "tr-4"] }),
        updatedAtMs: 5000
      });
      await db.enqueueOutbox({
        id: "op-fav-old",
        type: "setFavorite",
        entityId: "tr-2",
        payloadJSON: JSON.stringify({ isFavorite: false }),
        updatedAtMs: 1000
      });
      await db.enqueueOutbox({
        id: "op-fav-new",
        type: "setFavorite",
        entityId: "tr-2",
        payloadJSON: JSON.stringify({ isFavorite: true }),
        updatedAtMs: 2000
      });

      // Reconnect & sync
      server.setSimulatedOffline(false);
      const outbox = await db.fetchOutbox();
      const res = await server.sync(outbox);
      await db.removeOutbox(res.appliedOperationIds);
      await db.mergeSnapshot(res.snapshot);

      expect((await db.fetchOutbox()).length).toBe(0);
      expect(res.snapshot.playlists.some((p) => p.name === "Phone Offline Mix")).toBe(true);
      expect(res.snapshot.tracks.find((t) => t.id === "tr-2")?.isFavorite).toBe(true);
    } finally {
      rmSync(work, { recursive: true, force: true });
    }
  });
});
