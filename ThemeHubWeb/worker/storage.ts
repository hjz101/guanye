import type { Env } from "./types";

export interface StoredBlob {
  body: ReadableStream | ArrayBuffer;
  contentType: string;
  etag?: string;
  size?: number;
}

/**
 * Unified object storage adapter: uses R2 (`BUCKET`) when enabled, and falls back
 * seamlessly to Workers KV (`STORAGE_KV`, 25 MiB max per value, free plan included).
 */
export const blobStorage = {
  async put(
    env: Env,
    key: string,
    data: Uint8Array | string,
    options: { contentType: string; cacheControl?: string }
  ): Promise<void> {
    if (env.BUCKET) {
      await env.BUCKET.put(key, data, {
        httpMetadata: {
          contentType: options.contentType,
          cacheControl: options.cacheControl,
        },
      });
      return;
    }
    if (env.STORAGE_KV) {
      const value =
        typeof data === "string"
          ? data
          : data.byteOffset === 0 && data.byteLength === data.buffer.byteLength
            ? (data.buffer as ArrayBuffer)
            : (data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
      const size = typeof data === "string" ? new TextEncoder().encode(data).byteLength : data.byteLength;
      await env.STORAGE_KV.put(key, value, {
        metadata: {
          contentType: options.contentType,
          cacheControl: options.cacheControl ?? "",
          size,
        },
      });
      return;
    }
    throw new Error("未配置对象存储绑定（R2 BUCKET 或 STORAGE_KV）");
  },

  async get(env: Env, key: string): Promise<StoredBlob | null> {
    if (env.BUCKET) {
      const obj = await env.BUCKET.get(key);
      if (!obj) return null;
      return {
        body: obj.body,
        contentType: obj.httpMetadata?.contentType ?? "application/octet-stream",
        etag: obj.httpEtag,
        size: obj.size,
      };
    }
    if (env.STORAGE_KV) {
      const res = await env.STORAGE_KV.getWithMetadata<{ contentType?: string; size?: number }>(key, "arrayBuffer");
      if (!res.value) return null;
      return {
        body: res.value,
        contentType: res.metadata?.contentType ?? "application/octet-stream",
        size: res.metadata?.size ?? res.value.byteLength,
      };
    }
    return null;
  },

  async deleteMany(env: Env, keys: string[]): Promise<void> {
    if (keys.length === 0) return;
    if (env.BUCKET) {
      await env.BUCKET.delete(keys);
      return;
    }
    if (env.STORAGE_KV) {
      await Promise.all(keys.map((k) => env.STORAGE_KV!.delete(k)));
    }
  },
};
