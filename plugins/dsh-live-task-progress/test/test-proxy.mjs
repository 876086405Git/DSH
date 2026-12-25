import {
  hasEnvironmentProxy,
  isLoopbackHostname,
  normalizeProxyUrl,
  parseWindowsProxyRegistry,
  parseWindowsProxyServer,
} from '../lib/proxy.js'

const results = []
function check(name, condition, detail = '') {
  results.push(Boolean(condition))
  console.log(`${condition ? 'PASS' : 'FAIL'} ${name}${detail ? ` — ${detail}` : ''}`)
}

check('normalizes a bare host:port', normalizeProxyUrl('127.0.0.1:7890') === 'http://127.0.0.1:7890/')
check('keeps https proxy URLs', normalizeProxyUrl('https://proxy.example:8443') === 'https://proxy.example:8443/')
check('rejects SOCKS URLs', normalizeProxyUrl('socks5://127.0.0.1:1080') === undefined)
check('rejects garbage', normalizeProxyUrl('not a proxy') === undefined)
check('accepts empty text as unset', normalizeProxyUrl('   ') === undefined)

const plain = parseWindowsProxyServer('127.0.0.1:7890')
check('plain ProxyServer covers both schemes', plain?.http === 'http://127.0.0.1:7890/' && plain?.https === 'http://127.0.0.1:7890/')
const split = parseWindowsProxyServer('http=127.0.0.1:7890;https=127.0.0.1:7891;ftp=127.0.0.1:2121')
check('scheme-specific ProxyServer', split?.http === 'http://127.0.0.1:7890/' && split?.https === 'http://127.0.0.1:7891/')
check('SOCKS-only ProxyServer ignored', parseWindowsProxyServer('socks=127.0.0.1:1080') === undefined)

const off = 'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings\n    ProxyEnable    REG_DWORD    0x0\n    ProxyServer    REG_SZ    127.0.0.1:7890\n'
const on = 'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings\n    ProxyEnable    REG_DWORD    0x1\n    ProxyServer    REG_SZ    127.0.0.1:7890\n'
check('registry: disabled means no proxy', parseWindowsProxyRegistry(off) === undefined)
check('registry: enabled returns proxy', parseWindowsProxyRegistry(on)?.https === 'http://127.0.0.1:7890/')
check('env proxy detection (empty)', hasEnvironmentProxy({}) === false)
check('env proxy detection (HTTPS_PROXY)', hasEnvironmentProxy({ HTTPS_PROXY: 'http://127.0.0.1:7890' }) === true)
check('loopback: localhost bypass', isLoopbackHostname('localhost') === true)
check('loopback: IPv4 range bypass', isLoopbackHostname('127.0.0.1') === true)
check('loopback: bracketed IPv6 bypass', isLoopbackHostname('[::1]') === true)
check('loopback: public host not bypassed', isLoopbackHostname('example.com') === false)
check('loopback: domain starting with 127 is not an IP', !isLoopbackHostname('127.example.org'))
check('loopback: mapped IPv4 loopback subnet', isLoopbackHostname(new URL('http://[::ffff:127.0.0.2]').hostname))
check('loopback: mapped public IP stays proxied', !isLoopbackHostname('[::ffff:128.0.0.1]'))
check('loopback: absolute localhost name', isLoopbackHostname('localhost.'))

const failed = results.filter(value => !value)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exitCode = failed.length === 0 ? 0 : 1
