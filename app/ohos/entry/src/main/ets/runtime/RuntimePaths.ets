// Runtime paths derived strictly from the saved application Context.
export class RuntimePaths {
  readonly guestRoot: string;
  readonly home: string;
  readonly dshHome: string;
  readonly agentsHome: string;
  readonly workspace: string;
  readonly outputs: string;
  readonly linuxDirectory: string;

  constructor(filesDir: string) {
    this.guestRoot = filesDir + '/runtime/rootfs';
    this.home = this.guestRoot + '/root';
    this.dshHome = this.home + '/.dsh';
    this.agentsHome = this.home + '/.agents';
    this.workspace = this.home + '/workspace';
    this.outputs = this.workspace + '/DSH-Go';
    this.linuxDirectory = filesDir + '/linux-tools';
  }
}
