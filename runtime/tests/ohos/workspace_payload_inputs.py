"""Record the actual 0.3 scheduler and file-operation inputs used by workspace actors."""
import json
from pathlib import Path
import re
import runpy


def workspace_payload_inputs(payload, selected):
    directory = Path('node_modules/@deepseek-ai/dsh-tools/lib')
    pipeline = (payload / directory / 'pipeline.js').read_text()
    imports = re.findall(r'^import .* from "(\./[^"\n]+)";$', pipeline, re.M)
    if len(imports) != 1:
        raise ValueError('Expected one actual implementation import in the public tool pipeline')
    specifier = imports[0]
    tools = (payload / directory / 'index.js').read_text()
    if tools.count(json.dumps(specifier)) != 1:
        raise ValueError('ToolRuntime must import the same implementation as its public pipeline')
    implementation = (directory / specifier).as_posix()
    return list(dict.fromkeys([
        *selected, implementation,
        'node_modules/@deepseek-ai/dsh-util-file-operations/lib/index.js',
    ]))


def workspace_provider_pins(source, version):
    directory = source / 'runtime/patches'
    pins = json.loads((directory / 'pins.json').read_text())
    patcher = runpy.run_path(str(source / 'runtime/lib/rtbuild.py'))
    names, _ = patcher['select_dsh_patches'](pins, str(directory), 'ohos')
    providers = {'node_modules/@deepseek-ai/' + name + '/lib/index.js' for name in
                 ['dsh-fs-local', 'dsh-fs-sandbox', 'dsh-util-file-operations']}
    final = {}
    for patch in names:
        for name, value in pins['patches'][patch].get(version, {}).items():
            if name in providers:
                final[name] = {'sha256': value['after'], 'patch': patch}
    if final.keys() != providers:
        raise ValueError('Workspace provider pins are incomplete for ' + version)
    return final
