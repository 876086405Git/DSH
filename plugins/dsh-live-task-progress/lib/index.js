/**
 * Compatibility entry: the implementation lives in host.js so the Loader can
 * hot-load a changed host module under a fresh URL in a running process.
 */
export * from './host.js'
