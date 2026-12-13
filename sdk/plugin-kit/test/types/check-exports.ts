import { LIMITS, main } from '@dsh-go/plugin-kit/check'

const defaults: number[] = [
  LIMITS.viewBytes,
  LIMITS.handlerTimeoutMs,
  LIMITS.perPlugin.panels,
  LIMITS.textChars.toast,
]

void main(['--json'])
for (const stdin of [0, 'view.json', new URL('file:///view.json'), new Uint8Array()]) {
  const status: Promise<number> = main(['-', '--json'], {
    stdin,
    stdout: { write(_text: string) {} },
  })
  void status
}

// @ts-expect-error protocol defaults are frozen
LIMITS.viewBytes = 32768
// @ts-expect-error nested per-plugin defaults are frozen
LIMITS.perPlugin.panels = 4
// @ts-expect-error nested text limits are frozen
LIMITS.textChars.toast = 40
// @ts-expect-error stdin must be a path or file descriptor
void main(['-'], { stdin: false, stdout: { write(_text: string) {} } })

void defaults
