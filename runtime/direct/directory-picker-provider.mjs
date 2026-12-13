// App shortcuts and saved locations still use guest paths in Direct mode.
// Keep the native capability's configuration, lifetime and filesystem results.
import NativeDirectoryPicker from '/opt/dsh/node_modules/@deepseek-ai/dsh-host-directory-picker-browse/lib/index.js';
export { boundedInsert, fullyQualified, raceAbort } from '/opt/dsh/node_modules/@deepseek-ai/dsh-host-directory-picker-browse/lib/index.js';

export default class BrowseDirectoryPicker extends NativeDirectoryPicker {
  constructor(ctx, config) {
    super(ctx, config);
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    const native = super.capability();
    this.directCapability = direct ? {
      ...native,
      list: (path, signal) => native.list(direct.toHost(path), signal),
      createDirectory: (path, name) => native.createDirectory(direct.toHost(path), name),
    } : native;
  }

  capability() {
    return this.directCapability;
  }
}
