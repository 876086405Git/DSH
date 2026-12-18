// Images a client attaches to its input: checked against the session's limits
// at the wire boundary, then staged as private files the backend reads through
// ImageRefs. Staged files stay until the session closes (a queued input may
// read them late), unless the backend refused that input outright.
import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AgentError } from './errors.js';

// The channel's existing 4 MiB JSON frame must also carry text and the
// base64 expansion. This is a transport limit, not a provider limit.
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;
export const MEDIA_TYPES = new Set(['image/png', 'image/jpeg', 'image/gif', 'image/webp']);

export function imageLimits(limits) {
  if (limits === undefined) return null;
  return {
    ...limits,
    mediaTypes: limits.mediaTypes.filter(type => MEDIA_TYPES.has(type)),
    maxImageBytes: Math.min(limits.maxImageBytes, MAX_IMAGE_BYTES),
    maxMessageImageBytes: Math.min(limits.maxMessageImageBytes, MAX_IMAGE_BYTES),
  };
}

const invalid = message => new AgentError('bad-image', message);
const tooLarge = () => new AgentError('image-too-large', 'image bytes exceed the advertised limit');

// Header inspection supplies real dimensions without loading an image codec.
// It does not claim to decode or repair the image; the backend consumes the
// original bytes. The accepted formats are the formats in current backends.
export function dimensions(bytes) {
  const at = (offset, text) => bytes.subarray(offset, offset + text.length).equals(Buffer.from(text, 'latin1'));
  if (bytes.length >= 33 && at(0, '\x89PNG\r\n\x1a\n') && bytes.readUInt32BE(8) === 13 && at(12, 'IHDR')) {
    return { mediaType: 'image/png', width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) };
  }
  if (bytes.length >= 13 && (at(0, 'GIF87a') || at(0, 'GIF89a'))) {
    return { mediaType: 'image/gif', width: bytes.readUInt16LE(6), height: bytes.readUInt16LE(8) };
  }
  if (bytes.length >= 4 && bytes[0] === 0xff && bytes[1] === 0xd8) {
    let offset = 2;
    while (offset + 4 <= bytes.length && bytes[offset] === 0xff) {
      if (bytes[offset + 1] === 0xff) { offset++; continue; }
      const marker = bytes[offset + 1];
      if (marker === 0xd9 || marker === 0xda) break;
      if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) { offset += 2; continue; }
      const size = bytes.readUInt16BE(offset + 2);
      if (size < 2 || offset + 2 + size > bytes.length) break;
      if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker) && size >= 8) {
        return { mediaType: 'image/jpeg', width: bytes.readUInt16BE(offset + 7), height: bytes.readUInt16BE(offset + 5) };
      }
      offset += 2 + size;
    }
  }
  if (bytes.length >= 30 && at(0, 'RIFF') && at(8, 'WEBP')) {
    if (at(12, 'VP8 ') && at(23, '\x9d\x01\x2a')) {
      return { mediaType: 'image/webp', width: bytes.readUInt16LE(26) & 0x3fff, height: bytes.readUInt16LE(28) & 0x3fff };
    }
    if (at(12, 'VP8L') && bytes[20] === 0x2f) {
      const bits = bytes.readUInt32LE(21);
      return { mediaType: 'image/webp', width: (bits & 0x3fff) + 1, height: ((bits >>> 14) & 0x3fff) + 1 };
    }
    if (at(12, 'VP8X')) {
      return { mediaType: 'image/webp', width: bytes.readUIntLE(24, 3) + 1, height: bytes.readUIntLE(27, 3) + 1 };
    }
  }
  throw invalid('image format or dimensions could not be read');
}

/** Admit App input at the wire boundary, before any file or backend call. */
export function decodeImages(raw, backendLimits) {
  if (!Array.isArray(raw)) throw invalid('input.images must be an array');
  if (raw.length === 0) return [];
  const limits = imageLimits(backendLimits);
  if (limits === null) throw new AgentError('unsupported', 'this session does not accept images');
  if (raw.length > limits.maxImagesPerMessage) throw new AgentError('image-limit', 'too many images for one input');
  let total = 0;
  return raw.map(image => {
    if (!image || typeof image.base64 !== 'string' || typeof image.mediaType !== 'string'
      || (image.name !== undefined && (typeof image.name !== 'string' || image.name.length > 256))) {
      throw invalid('each image needs mediaType, base64 and an optional name');
    }
    // Bound the encoded input before allocating its decoded Buffer. Buffer's
    // own base64 decoder is permissive, so require the canonical wire form.
    if (image.base64.length > Math.ceil(limits.maxImageBytes / 3) * 4) throw tooLarge();
    const bytes = Buffer.from(image.base64, 'base64');
    if (bytes.length === 0 || bytes.toString('base64') !== image.base64) throw invalid('image.base64 must be canonical base64');
    total += bytes.length;
    if (bytes.length > limits.maxImageBytes || total > limits.maxMessageImageBytes) throw tooLarge();
    const info = dimensions(bytes);
    if (info.mediaType !== image.mediaType) throw invalid('image mediaType does not match its bytes');
    if (!limits.mediaTypes.includes(info.mediaType)) throw new AgentError('unsupported', 'this session does not accept this image type');
    if (info.width === 0 || info.height === 0) throw invalid('image dimensions must be positive');
    if (info.width > limits.maxImageDimension || info.height > limits.maxImageDimension || info.width * info.height > limits.maxImagePixels) {
      throw new AgentError('image-limit', 'image dimensions exceed the advertised limit');
    }
    return { ...info, ...(image.name === undefined ? {} : { name: image.name }), bytes };
  });
}

const closed = () => new AgentError('not-live', 'this session is no longer running on the host');

export class StagedImages {
  #directories = new Set();
  #staging = new Set();
  #closed = false;
  #disposal;

  /** Write decoded images and return their refs; release() removes them again. */
  async stage(images) {
    if (this.#closed) throw closed();
    const job = this.#write(images);
    this.#staging.add(job);
    try { return await job; } finally { this.#staging.delete(job); }
  }

  async #write(images) {
    const directory = await mkdtemp(join(tmpdir(), 'dsh-agent-images-'));
    this.#directories.add(directory);
    const release = async () => {
      await rm(directory, { recursive: true, force: true });
      this.#directories.delete(directory);
    };
    try {
      const refs = [];
      for (const image of images) {
        const id = randomUUID();
        const path = join(directory, id);
        await writeFile(path, image.bytes, { flag: 'wx', mode: 0o600 });
        refs.push({ id, width: image.width, height: image.height, mediaType: image.mediaType,
          ...(image.name === undefined ? {} : { name: image.name }), read: signal => readFile(path, { signal }) });
      }
      // A close that began while writing waits for this job and must find nothing left.
      if (this.#closed) throw closed();
      return { refs, release };
    } catch (error) {
      await release();
      throw error;
    }
  }

  /** Remove every staged file, including those of writes still in flight. A failed removal can be retried. */
  dispose() {
    this.#closed = true;
    this.#disposal ??= (async () => {
      await Promise.allSettled([...this.#staging]);
      await Promise.all([...this.#directories].map(async directory => {
        await rm(directory, { recursive: true, force: true });
        this.#directories.delete(directory);
      }));
    })().catch(error => {
      this.#disposal = undefined;
      throw error;
    });
    return this.#disposal;
  }
}
