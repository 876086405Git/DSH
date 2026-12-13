import { imageSize } from 'image-size';
import { fail } from './errors.js';

const MIME = Object.freeze({
  png: ['image/png', 'png'], jpg: ['image/jpeg', 'jpg'],
  jpeg: ['image/jpeg', 'jpg'], webp: ['image/webp', 'webp'], gif: ['image/gif', 'gif'],
});

export function inspectImage(bytes) {
  if (!Buffer.isBuffer(bytes) || bytes.length < 12) fail('response');
  const png = bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
  const jpeg = bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
  const gif = ['GIF87a', 'GIF89a'].includes(bytes.subarray(0, 6).toString('ascii'));
  const webp = bytes.subarray(0, 4).toString('ascii') === 'RIFF'
    && bytes.subarray(8, 12).toString('ascii') === 'WEBP';
  if (!png && !jpeg && !gif && !webp) fail('response');
  let measured;
  try { measured = imageSize(bytes); } catch { fail('response'); }
  const type = MIME[measured.type];
  if (!type || !Number.isSafeInteger(measured.width) || !Number.isSafeInteger(measured.height)
    || measured.width < 1 || measured.height < 1
    || measured.width > 16384 || measured.height > 16384
    || measured.width * measured.height > 64 * 1024 * 1024) fail('response');
  // This inspects container headers, not a full pixel decode or C2PA validation.
  return { mime: type[0], extension: type[1], width: measured.width, height: measured.height };
}

export function containsSecret(value, secret) {
  if (typeof value === 'string') return value.includes(secret);
  if (Array.isArray(value)) return value.some(item => containsSecret(item, secret));
  if (value && typeof value === 'object') {
    return Object.entries(value).some(([key, item]) => key.includes(secret) || containsSecret(item, secret));
  }
  return false;
}
