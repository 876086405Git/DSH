// Exact 1.9.1 SDK precondition after the complete core package patch, including
// the lazy reasoning helpers consumed by the 0.3 PiAI adapter.
// These are fixture identities. They neither activate core patches nor assert
// that later core commits or the complete core slice are compatible/ready.
export const piAiCoreSourcePins = Object.freeze({
  'dist/api/openai-completions.js': 'e5f5eed9fb231372aabffa6176d758d5359c65ddef6f80d707a6189ab781ad2b',
  'dist/api/openai-responses-shared.js': '223fb24b984124300b0a627b69744eb52224f264ce689ea401f0c2a499c48ad3',
  'dist/api/openai-responses.js': '0f892f48693c0c10f370066e9d5b7c77b7a5c76d2cdf12c7a47efb45f2aecd8f',
  'dist/api/anthropic-messages.js': '985d6b60b804a8f925f5b2f221f5c7849cf03dffa6743ce12e43eeee47c69b8f',
  'dist/api/anthropic-messages.lazy.js': '9a80acee1db01eb8bf558fac6768b30e5e81699accbd73d1fc9501381c61adc6',
  'dist/utils/overflow.js': 'e9c94fcfcf1af6e6f782d1358f7bc2a673d9fb9f270b54b3c0a0d357177f4ed7',
});
