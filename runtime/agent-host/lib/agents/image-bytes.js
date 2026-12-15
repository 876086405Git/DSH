// HTTP and Remote read the same already-registered session reference.
import { AgentError } from './hub.js';

export const MAX_AGENT_IMAGE_BYTES = 25 * 1024 * 1024;

export async function readAgentImage(hub, key, id, signal) {
  const ref = hub.image(key, id);
  const tooLarge = () => new AgentError('too-large', `the image is over ${MAX_AGENT_IMAGE_BYTES} bytes`);
  if (ref.bytes > MAX_AGENT_IMAGE_BYTES) throw tooLarge();
  // An absent byte count cannot bound the allocation inside this lazy reader.
  const bytes = await ref.read(signal);
  if (bytes.byteLength > MAX_AGENT_IMAGE_BYTES) throw tooLarge();
  return { ref, bytes };
}
