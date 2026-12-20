import { effects, checkEffects, type Capability, type DshGoService, type InvokeHostRoot, type McpServerSpec } from '../../types/index.js'
import { createTestHost } from '../../types/testing.js'

const feature: Capability = 'host-root'
const effect: InvokeHostRoot = effects.hostRoot('authorize')
checkEffects(effect, { userGesture: true, capabilities: { declared: [feature], features: [feature] } })

declare const service: DshGoService
const spec: McpServerSpec = {
  name: 'root',
  args: ['./lib/mcp.mjs'],
  capability: 'host-root',
  available: () => true,
}
const dispose = service.mcpServer('root', spec)
dispose()

// @ts-expect-error only authorize, terminal and settings are allowed
effects.hostRoot('exec')
// @ts-expect-error env is forbidden on plugin MCP servers
service.mcpServer('root', { name: 'root', args: ['./lib/mcp.mjs'], env: { TOKEN: '1' } })
// @ts-expect-error trusted cannot be enabled by a plugin
service.mcpServer('root', { name: 'root', args: ['./lib/mcp.mjs'], trusted: true })

const host = createTestHost({ pkg: { name: 'host-root-type-test' } })
const servers = host.mcpServers()
const trusted: false | undefined = servers[0]?.trusted
void trusted
