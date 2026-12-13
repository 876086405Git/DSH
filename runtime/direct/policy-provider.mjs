import { SandboxPolicyService as NativeSandboxPolicy } from '/opt/dsh/node_modules/@deepseek-ai/dsh-sandbox-policy/lib/index.js';
export { SANDBOX_MODES, setSandboxMode } from '/opt/dsh/node_modules/@deepseek-ai/dsh-sandbox-policy/lib/index.js';

export class SandboxPolicyService extends NativeSandboxPolicy {
  constructor(ctx, config = {}) {
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    super(ctx, direct ? {
      ...config,
      workspaceRoot: direct.toHost(config.workspaceRoot ?? process.cwd()),
      additionalWritableRoots: config.additionalWritableRoots?.map(direct.toHost),
    } : config);
  }

  resolve(request) {
    const policy = super.resolve(request);
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    return direct ? {
      ...policy,
      workspaceRoot: direct.toHost(policy.workspaceRoot),
      ...(policy.additionalWritableRoots === undefined ? {} : {
        additionalWritableRoots: policy.additionalWritableRoots.map(direct.toHost),
      }),
    } : policy;
  }
}

export default SandboxPolicyService;
