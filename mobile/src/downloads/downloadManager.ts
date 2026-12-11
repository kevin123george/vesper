import type { DownloadRecord, Track } from "../types/models";
import type { LocalDatabase } from "../storage/localDatabase";
import { APP_BRAND } from "../config/brand";

export interface FileInfoResult {
  exists: boolean;
  size: number;
}

/**
 * Filesystem adapter backed by `expo-file-system` on Android and Node/Bun `fs` in automated tests.
 */
export interface DownloadFileSystem {
  readonly baseDir: string;
  ensureDir(): Promise<void>;
  getInfo(uri: string): Promise<FileInfoResult>;
  listFiles(): Promise<Array<{ uri: string; name: string; size: number }>>;
  appendBytes(uri: string, chunk: Uint8Array, overwriteFromStart: boolean): Promise<void>;
  move(fromUri: string, toUri: string): Promise<void>;
  remove(uri: string): Promise<void>;
}

export async function createExpoDownloadFileSystem(): Promise<DownloadFileSystem> {
  const FS = await import("expo-file-system");
  const baseDir = `${FS.documentDirectory ?? ""}vesper-downloads/`;

  function toBase64(bytes: Uint8Array): string {
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  const fs: DownloadFileSystem = {
    baseDir,
    async ensureDir() {
      const info = await FS.getInfoAsync(baseDir);
      if (!info.exists) {
        await FS.makeDirectoryAsync(baseDir, { intermediates: true });
      }
    },
    async getInfo(uri) {
      const info = await FS.getInfoAsync(uri);
      return { exists: info.exists, size: info.exists && "size" in info ? Number(info.size ?? 0) : 0 };
    },
    async listFiles() {
      await fs.ensureDir();
      const names = await FS.readDirectoryAsync(baseDir);
      const out: Array<{ uri: string; name: string; size: number }> = [];
      for (const name of names) {
        const uri = `${baseDir}${name}`;
        const info = await fs.getInfo(uri);
        if (info.exists) out.push({ uri, name, size: info.size });
      }
      return out;
    },
    async appendBytes(uri, chunk, overwriteFromStart) {
      if (overwriteFromStart) {
        await FS.writeAsStringAsync(uri, toBase64(chunk), { encoding: FS.EncodingType.Base64 });
        return;
      }
      const existing = await fs.getInfo(uri);
      if (!existing.exists || existing.size === 0) {
        await FS.writeAsStringAsync(uri, toBase64(chunk), { encoding: FS.EncodingType.Base64 });
        return;
      }
      const prevB64 = await FS.readAsStringAsync(uri, { encoding: FS.EncodingType.Base64 });
      const prevBin = atob(prevB64);
      const merged = new Uint8Array(prevBin.length + chunk.length);
      for (let i = 0; i < prevBin.length; i++) merged[i] = prevBin.charCodeAt(i);
      merged.set(chunk, prevBin.length);
      await FS.writeAsStringAsync(uri, toBase64(merged), { encoding: FS.EncodingType.Base64 });
    },
    async move(fromUri, toUri) {
      const target = await fs.getInfo(toUri);
      if (target.exists) await FS.deleteAsync(toUri, { idempotent: true });
      await FS.moveAsync({ from: fromUri, to: toUri });
    },
    async remove(uri) {
      await FS.deleteAsync(uri, { idempotent: true });
    }
  };
  return fs;
}

/**
 * Range-resumable audio downloader:
 * 1. Writes into `<trackId>.part`
 * 2. On resume, reads `.part` byte length and sends `Range: bytes=<offset>-`
 * 3. Verifies final byte length matches server `Content-Length`/`Content-Range`
 * 4. Atomically renames `.part` -> `<trackId>.<ext>`
 * 5. Enforces storage cap by evicting least-recently-played unpinned tracks while keeping pinned items
 */
export class DownloadManager {
  private storageCapBytes: number;
  private onProgress?: (record: DownloadRecord) => void;

  constructor(
    private readonly fs: DownloadFileSystem,
    private readonly db: LocalDatabase,
    storageCapBytes = APP_BRAND.defaultStorageCapMB * 1024 * 1024
  ) {
    this.storageCapBytes = storageCapBytes;
  }

  setProgressHandler(handler: (record: DownloadRecord) => void): void {
    this.onProgress = handler;
  }

  partUri(trackId: string): string {
    return `${this.fs.baseDir}${trackId}.part`;
  }

  finalUri(trackId: string, ext: string): string {
    const clean = ext.replace(/^\.+/, "") || "m4a";
    return `${this.fs.baseDir}${trackId}.${clean}`;
  }

  async localUriIfCompleted(track: Track): Promise<string | null> {
    const uri = this.finalUri(track.id, track.fileExtension);
    const info = await this.fs.getInfo(uri);
    return info.exists && info.size > 0 ? uri : null;
  }

  async totalDownloadedBytes(): Promise<number> {
    const files = await this.fs.listFiles();
    return files
      .filter((f) => !f.name.endsWith(".part"))
      .reduce((acc, f) => acc + f.size, 0);
  }

  async setStorageCapBytes(bytes: number): Promise<string[]> {
    this.storageCapBytes = Math.max(1 * 1024 * 1024, bytes);
    await this.db.setKV("storage_cap_bytes", String(this.storageCapBytes));
    return this.enforceStorageCap(new Set());
  }

  async removeDownload(trackId: string, ext: string): Promise<void> {
    await this.fs.remove(this.finalUri(trackId, ext));
    await this.fs.remove(this.partUri(trackId));
    await this.db.deleteDownload(trackId);
  }

  async downloadTrack(
    track: Track,
    remoteURL: string,
    opts?: { abortAfterBytes?: number; headers?: Record<string, string> }
  ): Promise<DownloadRecord> {
    await this.fs.ensureDir();
    const finalUri = this.finalUri(track.id, track.fileExtension);
    const existingFinal = await this.fs.getInfo(finalUri);
    if (
      existingFinal.exists &&
      existingFinal.size > 0 &&
      (track.sizeBytes === 0 || existingFinal.size === track.sizeBytes)
    ) {
      const done: DownloadRecord = {
        trackId: track.id,
        status: "completed",
        localUri: finalUri,
        bytesDownloaded: existingFinal.size,
        totalBytes: existingFinal.size,
        updatedAtMs: Date.now()
      };
      await this.db.upsertDownload(done);
      return done;
    }

    const partUri = this.partUri(track.id);
    const partInfo = await this.fs.getInfo(partUri);
    const existingOffset = partInfo.exists ? partInfo.size : 0;

    const headers: Record<string, string> = { ...(opts?.headers ?? {}) };
    if (existingOffset > 0) {
      headers.Range = `bytes=${existingOffset}-`;
    }

    const res = await fetch(remoteURL, { headers });
    if (res.status !== 200 && res.status !== 206 && res.status !== 416) {
      throw new Error(`Download failed with HTTP ${res.status}`);
    }

    let offset = 0;
    let expectedTotal = track.sizeBytes;
    let overwrite = true;

    if (res.status === 206) {
      offset = existingOffset;
      overwrite = false;
      const cr = res.headers.get("content-range");
      const totalMatch = cr?.match(/\/(\d+)$/);
      if (totalMatch) {
        expectedTotal = Number(totalMatch[1]);
      } else {
        const cl = Number(res.headers.get("content-length") ?? 0);
        if (cl > 0) expectedTotal = existingOffset + cl;
      }
    } else if (res.status === 200) {
      offset = 0;
      overwrite = true;
      const cl = Number(res.headers.get("content-length") ?? 0);
      if (cl > 0) expectedTotal = cl;
    } else if (res.status === 416) {
      offset = existingOffset;
      expectedTotal = existingOffset;
    }

    const emit = async (status: DownloadRecord["status"], bytes: number, errorMessage?: string) => {
      const rec: DownloadRecord = {
        trackId: track.id,
        status,
        localUri: status === "completed" ? finalUri : undefined,
        bytesDownloaded: bytes,
        totalBytes: Math.max(expectedTotal, bytes),
        errorMessage,
        updatedAtMs: Date.now()
      };
      await this.db.upsertDownload(rec);
      this.onProgress?.(rec);
    };

    await emit("downloading", offset);

    if (res.status !== 416) {
      const bodyBytes = new Uint8Array(await res.arrayBuffer());
      if (opts?.abortAfterBytes !== undefined && offset + bodyBytes.length >= opts.abortAfterBytes) {
        const take = Math.max(0, opts.abortAfterBytes - offset);
        const partial = bodyBytes.slice(0, take);
        if (partial.length > 0) {
          await this.fs.appendBytes(partUri, partial, overwrite);
        }
        await emit("paused", offset + partial.length);
        throw new Error("Download aborted mid-transfer");
      }
      await this.fs.appendBytes(partUri, bodyBytes, overwrite);
      offset += bodyBytes.length;
    }

    const verified = await this.fs.getInfo(partUri);
    if (expectedTotal > 0 && verified.size !== expectedTotal) {
      const msg = `Size mismatch: expected ${expectedTotal}, got ${verified.size}`;
      await emit("failed", verified.size, msg);
      throw new Error(msg);
    }

    await this.fs.move(partUri, finalUri);
    const completed: DownloadRecord = {
      trackId: track.id,
      status: "completed",
      localUri: finalUri,
      bytesDownloaded: verified.size,
      totalBytes: verified.size,
      updatedAtMs: Date.now()
    };
    await this.db.upsertDownload(completed);
    this.onProgress?.(completed);

    await this.enforceStorageCap(new Set([track.id]));
    return completed;
  }

  async enforceStorageCap(protectingIds: Set<string>): Promise<string[]> {
    let used = await this.totalDownloadedBytes();
    if (used <= this.storageCapBytes) return [];

    const candidates = await this.db.fetchEvictionCandidates(protectingIds);
    const evicted: string[] = [];

    for (const rec of candidates) {
      if (used <= this.storageCapBytes) break;
      if (rec.localUri) {
        const info = await this.fs.getInfo(rec.localUri);
        await this.fs.remove(rec.localUri);
        used = Math.max(0, used - (info.exists ? info.size : rec.totalBytes));
      }
      await this.db.deleteDownload(rec.trackId);
      evicted.push(rec.trackId);
    }
    return evicted;
  }

  async clearUnpinned(): Promise<string[]> {
    const candidates = await this.db.fetchEvictionCandidates(new Set());
    const evicted: string[] = [];
    for (const rec of candidates) {
      if (rec.localUri) await this.fs.remove(rec.localUri);
      await this.db.deleteDownload(rec.trackId);
      evicted.push(rec.trackId);
    }
    return evicted;
  }
}
