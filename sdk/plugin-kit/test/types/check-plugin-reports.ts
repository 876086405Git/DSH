import { checkPlugin, type PluginReport } from '../../types/check.js'

// This is the public shape returned when package.json cannot be read.
const unreadableReport: PluginReport = {
  kind: 'plugin',
  target: '/fixture/missing-plugin',
  unreadable: 'package.json not found',
}
void unreadableReport

void checkPlugin('/fixture/plugin').then((report) => {
  const viewCount: number | undefined = report.views?.length

  // @ts-expect-error views may be absent on an unreadable report
  const uncheckedCount: number = report.views.length

  void viewCount
  void uncheckedCount
})

const unreadableViewReport: PluginReport = {
  kind: 'plugin',
  target: '/fixture/plugin',
  views: [{
    where: 'views/main.json',
    unreadable: 'Cannot read views/main.json',
  }],
}
void unreadableViewReport

void checkPlugin('/fixture/plugin').then((report) => {
  for (const view of report.views ?? []) {
    const where: string = view.where

    if ('unreadable' in view) {
      const message: string = view.unreadable
      void message
    } else {
      const fatal: boolean = view.fatal
      const issueCount: number = view.issues.length
      void fatal
      void issueCount
    }

    // @ts-expect-error an unreadable view has no parsed fatal result
    const uncheckedFatal: boolean = view.fatal

    void where
    void uncheckedFatal
  }
})
