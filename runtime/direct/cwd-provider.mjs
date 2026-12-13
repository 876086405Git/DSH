import { WorkingDirectoryService as NativeWorkingDirectory } from '/opt/dsh/node_modules/@deepseek-ai/dsh-working-directory/lib/index.js';
export { WorkingDirectoryError } from '/opt/dsh/node_modules/@deepseek-ai/dsh-working-directory/lib/index.js';

export class WorkingDirectoryService extends NativeWorkingDirectory {
  get(session) {
    const cwd = super.get(session);
    return globalThis[Symbol.for('dsh.go.direct')]?.toHost(cwd) ?? cwd;
  }
}

export default WorkingDirectoryService;
