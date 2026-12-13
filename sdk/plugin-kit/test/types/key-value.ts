import { bind, keyValue, type View } from '@dsh-go/plugin-kit'

// @ts-expect-error A dictionary belongs in props.items, not the leading items overload.
keyValue({ count: 0 })

const arrayView: View = keyValue([['count', 0]], { title: 'Stats' })
const boundView: View = keyValue(bind('stats'))
const dictionaryView: View = keyValue({ items: { count: 0 }, title: 'Stats' })

void [arrayView, boundView, dictionaryView]
