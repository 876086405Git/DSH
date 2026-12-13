import { SchemaSet } from '@dsh-go/plugin-kit/check'

const resolved = new SchemaSet().resolve('#/$defs/binding', 'view.schema.json')
const file: string = resolved.file
const schema: unknown = resolved.schema

void [file, schema]
