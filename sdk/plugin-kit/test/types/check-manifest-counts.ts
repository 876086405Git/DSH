// Type-level consumer of the manifest checker's contribution counts.
import { checkManifest } from '../../types/check.js'

const report = checkManifest({
  name: 'turn-note-count-consumer',
  version: '1.0.0',
  dshGo: {
    v: 1,
    contributes: { 'turn.note': [{ id: 'turn' }] },
  },
})

if (report !== null) {
  const panelsCount: number = report.counts.panels
  const turnNoteCount: number | undefined = report.counts['turn.note']

  // @ts-expect-error a newer contribution count may be absent
  const definiteTurnNoteCount: number = report.counts['turn.note']

  // @ts-expect-error plugin is a placement, not a contribution-table key
  void report.counts.plugin

  void panelsCount
  void turnNoteCount
  void definiteTurnNoteCount
}
