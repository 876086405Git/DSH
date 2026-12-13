#!/usr/bin/env python3
"""Generate provider discovery package diffs from the published 0.3 release."""
import argparse
import difflib
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import tempfile

HERE = Path(__file__).resolve().parent
DSH_VERSION = '0.3.0-rc.1'
FILES = {
    'llm-index.js': 'dsh-llm/lib/index.js',
    'llm-types-index.js': 'dsh-llm/lib/types/index.js',
    'llm-index.d.ts': 'dsh-llm/lib/types/index.d.ts',
    'types.d.ts': 'dsh-llm/lib/types/types.d.ts',
    'typert.host.js': 'dsh-llm/lib/typert.host.js',
    'typert.remote-client.js': 'dsh-llm/lib/typert.remote-client.js',
    'typert.remote-client.d.ts': 'dsh-llm/lib/typert.remote-client.d.ts',
    'piai-index.js': 'dsh-llm-pi-ai/lib/index.js',
    'llm-source-index.ts': 'dsh-llm/src/index.ts',
    'llm-source-types.ts': 'dsh-llm/src/types.ts',
    'piai-source-discovery.ts': 'dsh-llm-pi-ai/src/discovery.ts',
    'remotes-client.js': 'dsh-api-remotes/lib/client.js',
}
PURPOSES = {
    'dsh-llm': 'Carry per-request discovery headers and a separate Remote capability; 0.3 drops the field. Tested by provider-discovery-headers.test.mjs.',
    'dsh-llm-pi-ai': 'Let draft headers replace or clear stored headers for one discovery; 0.3 reads only stored headers. Tested by provider-discovery-headers.test.mjs.',
    'dsh-api-remotes': 'Carry the same header-aware capability in the browser Remote assembly; 0.3 omits it. Tested by provider-discovery-headers.test.mjs.',
}
HEADER_DESCRIPTION = 'Request headers for this interrogation only; omission uses the stored profile, and an empty list clears it.'
KEY_DESCRIPTION = 'Credential for this interrogation alone; the harness never stores it.'


def replace(text, before, after):
    if text.count(before) != 1:
        raise ValueError('expected one published source match: ' + repr(before[:100]))
    return text.replace(before, after, 1)


def section(text, start, end):
    begin = text.index(start)
    finish = text.index(end, begin + len(start))
    return text[begin:finish]


def header_schema(strict):
    return {'type': 'array', 'items': {'type': 'object', 'properties': {
        'name': {'type': 'string'}, 'value': {'type': 'string'}},
        'required': ['name', 'value'], 'additionalProperties': not strict},
        'description': HEADER_DESCRIPTION}


def remote_code(text, browser=False):
    # Reuse the published discovery codecs and their full Host aggregate. Only
    # this request shape changes; rebuilding the workspace loses unrelated faces.
    for strict in (False, True):
        suffix = '_strict' if strict else ''
        symbol = '_deepseek_ai_dsh_llm_llm_discoverModels_parameter_1' + suffix + '$schema'
        if browser:
            current = section(text, 'const ' + symbol + '=', ';let ')
            anchor = '"apiKey":zod.z.string().optional().describe(`' + KEY_DESCRIPTION + '`)'
            member = ',"headers":zod.z.array(zod.z.' + ('strictObject' if strict else 'object')
            member += '({name:zod.z.string(),value:zod.z.string()})).optional().describe(' + json.dumps(HEADER_DESCRIPTION) + ')'
        else:
            current = section(text, 'const ' + symbol + ' = ', '\nlet ' if not strict else '\n\n')
            anchor = "  'apiKey': z.string().optional().describe('" + KEY_DESCRIPTION + "'),"
            member = "\n  'headers': z.array(z." + ('strictObject' if strict else 'object')
            member += "({ name: z.string(), value: z.string() })).optional().describe('" + HEADER_DESCRIPTION + "'),"
        text = replace(text, current, replace(current, anchor, anchor + member))
    start = '"llm/discoverModels":{' if browser else "    'llm/discoverModels': {"
    end = '"llm/listConfigurableProviders":{' if browser else "    'llm/listConfigurableProviders': {"
    original = section(text, start, end)
    updated = original
    if browser:
        for strict in (False, True):
            tail = '"apiKey":{"type":`string`,"description":`' + KEY_DESCRIPTION + '`}},"required":[],"additionalProperties":' + str(not strict).lower()
            member = ',"headers":' + json.dumps(header_schema(strict), ensure_ascii=False, separators=(',', ':'))
            updated = replace(updated, tail, tail.replace('}},"required"', '}' + member + '},"required"'))
    else:
        def add_schema(match):
            value = json.loads(match.group(1))
            if set(value.get('properties', {})) == {'provider', 'baseURL', 'api', 'apiKey'}:
                value['properties']['headers'] = header_schema(not value['additionalProperties'])
                return 'jsonSchema: ' + json.dumps(value, ensure_ascii=False, separators=(',', ':')) + ','
            return match.group(0)
        updated = re.sub(r'jsonSchema: (\{[^\n]+\}),', add_schema, updated)
    duplicate = updated.replace('llm/discoverModels', 'llm/discoverModelsWithHeaders')
    duplicate = duplicate.replace('remoteDiscoverModels', 'remoteDiscoverModelsWithHeaders')
    return replace(text, original, updated + duplicate)


def runtime_code(text, bundled):
    indent = '\t' if bundled else '    '
    name = '_remoteDiscoverModels_decorators'
    text = replace(text, 'let ' + name + ';', 'let ' + name + ';\n' + indent + 'let _remoteDiscoverModelsWithHeaders_decorators;')
    quote = '"' if bundled else "'"
    assignment = name + ' = [Remote(' + quote + 'discoverModels' + quote + ')];'
    text = replace(text, assignment, assignment + '\n' + indent * 3 + assignment.replace('discoverModels', 'discoverModelsWithHeaders').replace('remoteDiscoverModels_', 'remoteDiscoverModelsWithHeaders_'))
    start = indent * 3 + '__esDecorate(this, null, ' + name + ', '
    block = section(text, start, 'null, _instanceExtraInitializers);') + 'null, _instanceExtraInitializers);'
    text = replace(text, block, block + '\n' + block.replace('remoteDiscoverModels', 'remoteDiscoverModelsWithHeaders'))
    anchor = indent * 2 + '/**\n' + indent * 2 + ('*' if bundled else ' *') + ' Resolve the retry policy captured when one provider route was registered.'
    method = indent * 2 + 'remoteDiscoverModelsWithHeaders(settingsNs, request, signal) {\n'
    method += indent * 3 + 'return this.remoteDiscoverModels(settingsNs, request, signal);\n' + indent * 2 + '}\n'
    return replace(text, anchor, method + anchor)


def host_model(text):
    marker = '  model: '
    start = text.index(marker) + len(marker)
    model, length = json.JSONDecoder().raw_decode(text[start:])
    for service in model['services']:
        for index, member in enumerate(service['members']):
            if member.get('name') == 'remoteDiscoverModels':
                clone = dict(member)
                clone['name'] = 'remoteDiscoverModelsWithHeaders'
                clone['signature'] = member['signature'].replace('discoverModels', 'discoverModelsWithHeaders').replace('remoteDiscoverModels', 'remoteDiscoverModelsWithHeaders')
                service['members'].insert(index + 1, clone)
                break
    for service in model['services']:
        for declaration in service['types']:
            if declaration['name'] == 'LlmModelDiscoveryRequest':
                declaration['declaration'] = replace(declaration['declaration'], '    apiKey?: string;\n',
                    '    apiKey?: string;\n    headers?: Array<{ name: string; value: string }>;\n')
    rendered = json.dumps(model, ensure_ascii=False, indent=2)
    return text[:start] + rendered.replace('\n', '\n  ') + text[start + length:]


def build_candidate(prefix, output):
    scope = prefix / 'node_modules/@deepseek-ai'
    values = {name: (scope / path).read_text(encoding='utf-8') for name, path in FILES.items()}
    for name, bundled in [('llm-index.js', True), ('llm-types-index.js', False)]:
        values[name] = runtime_code(values[name], bundled)
    declaration = '    remoteDiscoverModels(settingsNs: string, request: LlmModelDiscoveryRequest, signal: AbortSignal): Promise<LlmDiscoveredModel[]>;'
    values['llm-index.d.ts'] = replace(values['llm-index.d.ts'], declaration,
        declaration + '\n' + declaration.replace('remoteDiscoverModels', 'remoteDiscoverModelsWithHeaders'))
    values['types.d.ts'] = replace(values['types.d.ts'], '    apiKey?: string;\n}',
        '    apiKey?: string;\n    /** ' + HEADER_DESCRIPTION + ' */\n    headers?: Array<{ name: string; value: string }>;\n}')
    values['typert.host.js'] = host_model(remote_code(values['typert.host.js']))
    values['typert.remote-client.js'] = remote_code(values['typert.remote-client.js'])
    values['typert.remote-client.d.ts'] = ''.join(line + (line.replace('discoverModels', 'discoverModelsWithHeaders')
        if 'discoverModels' in line else '') for line in values['typert.remote-client.d.ts'].splitlines(True))
    values['piai-index.js'] = replace(values['piai-index.js'],
        'const headers = new Headers(stored?.headers === void 0 ? void 0 : Object.entries(stored.headers));',
        'const configuredHeaders = request.headers?.map(({ name, value }) => [name, value]) ?? (stored?.headers === void 0 ? void 0 : Object.entries(stored.headers));\n\t\tconst headers = new Headers(configuredHeaders);')
    values['remotes-client.js'] = remote_code(values['remotes-client.js'], browser=True)
    spec = importlib.util.spec_from_file_location('provider_rtbuild', HERE.parent / 'lib/rtbuild.py')
    rtbuild = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rtbuild)
    sources = {'packages/llm/llm/src/index.ts': 'llm-source-index.ts',
               'packages/llm/llm/src/types.ts': 'llm-source-types.ts',
               'packages/llm/llm-pi-ai/src/discovery.ts': 'piai-source-discovery.ts'}
    for path, hunks in rtbuild.parse_unified_diff((HERE / 'source.patch').read_text(encoding='utf-8')):
        name = sources[path]
        values[name] = rtbuild.apply_hunks(values[name], hunks, path)
    output.mkdir(parents=True, exist_ok=True)
    for name, value in values.items():
        # A release map describes the unpatched program. Do not advertise it for
        # the changed file; source TS remains available for debugging and tools.
        value = re.sub(r'^//# sourceMappingURL=.*\n?', '', value, flags=re.MULTILINE)
        (output / name).write_text(value, encoding='utf-8', newline='\n')


def publish_patch(path, text):
    pending = path.with_name(path.name + '.tmp')
    pending.write_text(text, encoding='utf-8', newline='\n')
    pending.replace(path)


def validate_output(output, *inputs):
    output = output.resolve()
    for source in inputs:
        source = source.resolve()
        if output == source or output.is_relative_to(source):
            raise ValueError('output must be outside each read-only input: ' + str(source))
    return output


def package_artifacts(prefix, build):
    prefix, build = prefix.resolve(), build.resolve()
    patches = {}
    pins = {'schema': 2, 'patches': {}, 'targetSets': {}}
    for package in sorted({Path(relative).parts[0] for relative in FILES.values()}):
        manifest = prefix / 'node_modules/@deepseek-ai' / package / 'package.json'
        if json.loads(manifest.read_text(encoding='utf-8'))['version'] != DSH_VERSION:
            raise ValueError('expected untouched ' + DSH_VERSION + ' package: ' + package)
    for output, package_path in FILES.items():
        relative = 'node_modules/@deepseek-ai/' + package_path
        before = (prefix / relative).read_bytes()
        after = (build / 'candidate' / output).read_bytes()
        if after == before:
            continue
        package = Path(package_path).parts[0]
        name = package + '.diff'
        if name not in patches:
            patches[name] = '# ' + PURPOSES[package] + '\n'
            pins['patches'][name] = {DSH_VERSION: {}}
        # Unified diff splits physical LF lines, including U+2028 in JS strings.
        def lines(data):
            pieces = data.decode('utf-8').split('\n')
            return [part + '\n' for part in pieces[:-1]] + ([pieces[-1]] if pieces[-1] else [])
        chunks = difflib.unified_diff(lines(before), lines(after), 'a/' + relative, 'b/' + relative)
        patches[name] += ''.join(line if line.endswith('\n') else
                                line + '\n\\ No newline at end of file\n' for line in chunks)
        pins['patches'][name][DSH_VERSION][relative] = {
            'before': hashlib.sha256(before).hexdigest(),
            'after': hashlib.sha256(after).hexdigest(),
        }
    if not patches:
        raise ValueError('source patch produced no provider discovery changes')
    names = sorted(patches)
    pins['targetSets'] = {target: names for target in ['android', 'ohos']}
    return patches, pins


def publish_artifacts(prefix, build, output):
    output = validate_output(output, prefix, build, HERE.parent.parent)
    patches, pins = package_artifacts(prefix, build)
    output.mkdir(parents=True, exist_ok=True)
    for name in sorted(patches):
        publish_patch(output / name, patches[name])
    publish_patch(output / 'pins.json', json.dumps(pins, indent=2, sort_keys=True) + '\n')
    return sorted(patches)


def generate(prefix, output):
    prefix = prefix.resolve()
    output = validate_output(output, prefix, HERE.parent.parent)
    with tempfile.TemporaryDirectory(prefix='dsh-provider-headers-') as directory:
        build = Path(directory)
        build_candidate(prefix, build / 'candidate')
        return publish_artifacts(prefix, build, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prefix', type=Path, required=True,
                        help='untouched ' + DSH_VERSION + ' npm prefix, without downstream patches')
    parser.add_argument('--output', type=Path, required=True,
                        help='isolated artifact directory, outside inputs and this repository')
    args = parser.parse_args()
    names = generate(args.prefix, args.output)
    print('Generated', len(names), 'package diffs and partial pins in', args.output)


if __name__ == '__main__':
    main()
