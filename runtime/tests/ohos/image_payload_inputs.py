"""Read the selected package pins used by the attachment image runners."""
import json
from pathlib import Path
import runpy


ATTACHMENT = 'node_modules/@deepseek-ai/dsh-attachment-local/lib/index.js'
IMAGE_PATCH = 'ohos/dsh-attachment-local.diff'


def image_patch_inputs(source, payload):
    config_path = source / 'runtime/ohos/package/composition.json'
    config = json.loads(config_path.read_text())
    version_path = payload / 'node_modules/@deepseek-ai/dsh/package.json'
    version = json.loads(version_path.read_text())['version']
    if version != config['dshVersion']:
        raise ValueError('Image input DSH version differs from composition')
    directory = source / 'runtime/patches'
    pins_path = directory / 'pins.json'
    pins = json.loads(pins_path.read_text())
    patcher_path = source / 'runtime/lib/rtbuild.py'
    patcher = runpy.run_path(str(patcher_path))
    names, _ = patcher['select_dsh_patches'](pins, str(directory), 'ohos')
    if IMAGE_PATCH not in names or ATTACHMENT not in pins['patches'][IMAGE_PATCH].get(version, {}):
        raise ValueError('Current OH attachment image patch is not selected')
    final = {}
    current = []
    for patch in names:
        values = pins['patches'][patch].get(version, {})
        if values:
            current.append(directory / patch)
        for name, value in values.items():
            final[name] = {'sha256': value['after'], 'patch': patch}
    return {'config': config, 'version': version, 'pins': pins, 'names': names, 'final': final,
            'sources': [Path(__file__).resolve(), config_path, version_path, pins_path,
                        directory / 'series', patcher_path, *current]}
