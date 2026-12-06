#!/usr/bin/env python3
"""Check shared Android schemas against the pinned iOS catalog."""
import argparse
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import tempfile


IOS_SHA256 = 'ec04e096af7d632e86f9b0e39a28fbf7f74042e1df7b46db825b5cb7bbfe810e'
SHARED_TOOLS = frozenset({
    'apps', 'open', 'intent', 'notify', 'clipboard', 'screen', 'collect',
    'tap', 'type', 'scroll', 'key', 'tap_xy', 'handoff',
})
ANDROID_ONLY_TOOLS = frozenset({
    'android_shell', 'diagnostics', 'calendar_list', 'run', 'task',
})
# Each literal alternative relaxes only the former numbered-target requirement.
LITERAL_TARGETS = {
    'tap': ('text', None, ['screen', 'id']),
    'type': ('target_text', ['text'], ['screen', 'id', 'text']),
    'scroll': ('text', ['direction'], ['screen', 'direction']),
}
TAP_XY_EXTENSIONS = frozenset({'action', 'x2', 'y2', 'duration_ms'})


class CatalogError(ValueError):
    pass


def without_descriptions(value):
    if isinstance(value, dict):
        # A property named "description" (for example intent.description) is
        # itself a schema object, not a description annotation.
        return {key: without_descriptions(item) for key, item in value.items()
                if not (key == 'description' and isinstance(item, str))}
    if isinstance(value, list):
        return [without_descriptions(item) for item in value]
    return value


def tool_index(catalog, label):
    if not isinstance(catalog, list):
        raise CatalogError(f'{label}: expected a tool array')
    indexed = {}
    for tool in catalog:
        if not isinstance(tool, dict) or not isinstance(tool.get('name'), str):
            raise CatalogError(f'{label}: tool has no string name')
        name = tool['name']
        if name in indexed:
            raise CatalogError(f'{label}: duplicate tool {name}')
        indexed[name] = without_descriptions(tool)
    return indexed


def canonical(value):
    # JSON comparison also distinguishes boolean values from numeric 0 and 1.
    return json.dumps(value, sort_keys=True, separators=(',', ':'), ensure_ascii=False)


def compare_catalogs(android, ios):
    actual = tool_index(android, 'Android')
    expected = tool_index(ios, 'iOS')
    if set(expected) != SHARED_TOOLS:
        raise CatalogError('iOS: pinned catalog must contain the 13 shared tools')
    unknown = set(actual) - SHARED_TOOLS - ANDROID_ONLY_TOOLS
    missing = SHARED_TOOLS - set(actual)
    if unknown:
        raise CatalogError('Android: unrecognized tools: ' + ', '.join(sorted(unknown)))
    if missing:
        raise CatalogError('Android: missing shared tools: ' + ', '.join(sorted(missing)))
    for name in sorted(SHARED_TOOLS):
        schema = actual[name].get('inputSchema')
        if not isinstance(schema, dict) or not isinstance(schema.get('properties'), dict):
            raise CatalogError(f'{name}: expected an object schema with properties')
        properties = schema['properties']
        if name in LITERAL_TARGETS:
            parameter, relaxed_required, original_required = LITERAL_TARGETS[name]
            if parameter in properties:
                required_matches = ('required' not in schema if relaxed_required is None
                                    else canonical(schema.get('required')) == canonical(relaxed_required))
                if not required_matches:
                    raise CatalogError(f'{name}: unexpected required fields for the literal target alternative')
                del properties[parameter]
                schema['required'] = original_required
        if name == 'tap_xy':
            for parameter in TAP_XY_EXTENSIONS:
                properties.pop(parameter, None)
        if canonical(actual[name]) != canonical(expected[name]):
            raise CatalogError(f'{name}: shared schema differs from the pinned iOS catalog')
    return len(expected)


def read_pinned_catalog(path):
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if digest != IOS_SHA256:
        raise CatalogError(f'iOS catalog SHA256 changed: {digest}; expected {IOS_SHA256}')
    return json.loads(data)


def diagnostics_constants(source):
    string = r'"(?:[^"\\\r\n]|\\.)*"'
    name_pattern = rf'^[ \t]*const val NAME[ \t]*=[ \t]*{string}[ \t]*$'
    strings = rf'(?:{string}(?:\s*,\s*{string})*\s*,?)?'
    sections_pattern = rf'^[ \t]*val SECTIONS[ \t]*=[ \t]*listOf\(\s*{strings}\s*\)[ \t]*$'
    declarations = []
    for label, pattern in [('NAME', name_pattern), ('SECTIONS', sections_pattern)]:
        matches = re.findall(pattern, source, flags=re.MULTILINE)
        if len(matches) != 1:
            raise CatalogError(f'DiagnosticsTool: expected one literal {label} declaration')
        declarations.append(matches[0])
    return ('package io.github.ccch1mneyyy.dsh_app.phone\n'
            'object DiagnosticsTool {\n' + '\n'.join(declarations) + '\n}\n')


def export_android(root, kotlinc, java):
    android = root / 'app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone'
    constants = diagnostics_constants((android / 'DiagnosticsTool.kt').read_text(encoding='utf-8'))
    with tempfile.TemporaryDirectory(prefix='ios-phone-catalog-') as directory:
        temporary = pathlib.Path(directory)
        projection = temporary / 'DiagnosticsCatalogConstants.kt'
        projection.write_text(constants, encoding='utf-8')
        jar = temporary / 'catalog.jar'
        subprocess.run([
            kotlinc, str(android / 'PhoneToolCatalog.kt'), str(android / 'Json.kt'),
            str(root / 'tooling/ios/phone/export-catalog.kt'), str(projection),
            '-include-runtime', '-d', str(jar),
        ], check=True)
        return json.loads(subprocess.check_output([java, '-jar', str(jar)]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=pathlib.Path, default=pathlib.Path.cwd())
    parser.add_argument('--kotlinc', default='kotlinc')
    parser.add_argument('--java', default='java')
    args = parser.parse_args()
    root = args.repo.resolve()
    try:
        ios = read_pinned_catalog(root / 'runtime/ios/phone/catalog.json')
        android = export_android(root, args.kotlinc, args.java)
        count = compare_catalogs(android, ios)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f'FAIL: {error}', file=sys.stderr)
        return 1
    print(f'PASS: {count} shared tool schemas match; pinned iOS SHA256 {IOS_SHA256}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
