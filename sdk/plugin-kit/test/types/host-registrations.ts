import { createTestHost } from '@dsh-go/plugin-kit/testing'
import { checkManifest } from '@dsh-go/plugin-kit/check'

const pkg = { name: 'host-registration-consumer', version: '1.0.0' }
const registrations = createTestHost({ pkg }).registrations()
const groups: string[][] = [
  registrations.panels,
  registrations.strips,
  registrations.notes,
  registrations.handlers,
  registrations.dataPanels,
]
checkManifest(pkg, { registrations })

// @ts-expect-error registration ids are strings
registrations.panels.push(1)

void groups
