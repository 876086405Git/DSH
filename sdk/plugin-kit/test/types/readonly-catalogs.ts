import * as kit from '@dsh-go/plugin-kit'

const source = kit.tabs({ v: 2, items: [{ label: 'Edit', children: [kit.form({ submit: 'save', children: [kit.textField({ label: 'Name', bind: 'data.name' })] })] }] })
kit.adaptView(source, { components: kit.COMPONENTS })

const components: string[] = ['tabs', 'form', 'textField']
kit.adaptView(source, { components })

kit.hasSurface({ surfaces: kit.SURFACES }, 'panels')

const surfaces: string[] = ['panels']
kit.hasSurface({ surfaces }, 'panels')
