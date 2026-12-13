// Pure schema-form section planning and namespace classification, shared by
// the engine settings UI and plugin seam inventory without pulling UI widgets
// into non-UI state layers.

import 'package:flutter/widgets.dart';

import '../engine_settings_state.dart';
import 'namespace_copy.dart';
import 'schema_fields.dart';

/// One field placed on a page.
@immutable
class SchemaFieldSpec {
  const SchemaFieldSpec(
    this.ns,
    this.path, {
    this.copy = const FieldCopy(),
    this.icon,
    this.keyboardType,
    this.fallbackNode,
  });

  final String ns;
  final List<String> path;
  final FieldCopy copy;
  final IconData? icon;
  final TextInputType? keyboardType;

  /// A single unsupported branch at this value path, never a writable field.
  final SchemaNode? fallbackNode;

  FieldRef get ref => FieldRef(ns, path);

  String get key => path.isEmpty ? ns : path.last;
}

class SchemaFormSection {
  const SchemaFormSection({this.title, this.fields = const [], this.children, this.footer});

  final String? title;
  final List<SchemaFieldSpec> fields;

  /// Rows built by the page; replace [fields].
  final List<Widget>? children;
  final String? footer;
}

/// Fields grouped by their object path. Unsupported intersection branches
/// get their own local fallback; recursive schemas stop at the repeated node.
List<SchemaFormSection> schemaSections(
  SettingsNamespaceView view, {
  Map<String, FieldCopy> copy = const {},
  String? title,
}) {
  final sections = <SchemaFormSection>[];
  void fallback(SchemaNode node, List<String> path, String? heading) {
    sections.add(
      SchemaFormSection(
        title: heading,
        fields: [
          SchemaFieldSpec(
            view.ns,
            path,
            fallbackNode: node,
            copy: FieldCopy(label: heading ?? title ?? humanizeKey(view.ns)),
          ),
        ],
      ),
    );
  }

  // Resolve visibility against the complete schema: later intersect members
  // can hide a path contributed by an earlier member. Do this before
  // unsupported branches are collapsed into explicit web rows.
  bool hiddenPath(List<String> path) {
    for (var length = 0; length <= path.length; length++) {
      final resolved = schemaAt(view.schema, path.take(length).toList());
      if (resolved != null && kindOf(resolved) == FieldKind.hidden) return true;
    }
    return false;
  }

  bool nativeField(SchemaFieldSpec field) {
    if (field.fallbackNode != null) return false;
    final node = schemaAt(view.schema, field.path);
    if (node == null) return false;
    return !{FieldKind.hidden, FieldKind.group, FieldKind.readOnly}.contains(kindOf(node));
  }

  void collapseUnsupported(int start, SchemaNode source, List<String> path, String? heading) {
    if (sections.length == start || sections.skip(start).any((section) => section.fields.any(nativeField))) return;
    sections.removeRange(start, sections.length);
    fallback(source, path, heading);
  }

  void walk(SchemaNode source, List<String> prefix, String? heading, Set<SchemaNode> ancestors) {
    // An optional object (`union([object, const(undefined)])`) is its fields.
    final node = schemaValueOf(source);
    if (source.meta.hidden || source.effective.meta.hidden || node.meta.hidden || hiddenPath(prefix)) return;
    if (ancestors.contains(node) || ancestors.length >= 32) {
      fallback(source, prefix, heading);
      return;
    }
    final next = {...ancestors, node};
    final start = sections.length;
    if (node.type == 'intersect') {
      for (final member in node.list) {
        walk(member, prefix, heading, next);
      }
      collapseUnsupported(start, source, prefix, heading);
      return;
    }
    if (node.type != 'object') {
      fallback(source, prefix, heading);
      return;
    }
    if (node.dict.isEmpty) {
      fallback(source, prefix, heading);
      return;
    }
    final leaves = <SchemaFieldSpec>[];
    final groups = <(String, SchemaNode, String)>[];
    for (final MapEntry(:key, :value) in node.dict.entries) {
      final path = [...prefix, key];
      final dotted = path.join('.');
      if (value.meta.hidden || value.effective.meta.hidden || hiddenPath(path)) continue;
      final held = schemaValueOf(value).type;
      if (held == 'object' || held == 'intersect') {
        groups.add((key, value, labelFor(key, value, copy[dotted] ?? const FieldCopy())));
      } else if (kindOf(value) != FieldKind.hidden) {
        leaves.add(SchemaFieldSpec(view.ns, path, copy: copy[dotted] ?? const FieldCopy()));
      }
    }
    if (leaves.isNotEmpty) sections.add(SchemaFormSection(title: heading, fields: leaves));
    for (final (key, child, label) in groups) {
      walk(child, [...prefix, key], prefix.isEmpty || heading == null ? label : '$heading · $label', next);
    }
    collapseUnsupported(start, source, prefix, heading);
  }

  walk(view.schema, const [], title, <SchemaNode>{});
  return sections;
}

/// Whether a namespace has anything a form would show. A web fallback row
/// alone is not a native form: such a namespace stays with the plugin's
/// island or web page (#44), and fallback rows only fill gaps beside fields.
bool hasFormFields(SettingsNamespaceView view) =>
    schemaSections(view).any((s) => s.fields.any((f) => f.fallbackNode == null));

/// A namespace's page title.
String namespaceTitle(String ns) => namespaceTitles[ns] ?? humanizeKey(ns);

/// Namespaces that have a curated page of their own.
const curatedNamespaces = {
  'subagent',
  'subagent-model-selection-settings',
  'agent-loop',
  'system-prompt',
  'action-cards',
  'bash-sandbox',
  'pwsh-sandbox',
  'web',
  'web-search-deepseek',
  'web-deepseek-api',
  'ui-settings',
  'ui-chat',
  'ui-conversation',
  'session-log-deepseek',
  // 设置 › 图像与视频.
  'dsh-media',
  'media',
};

/// The engine's own plumbing and the web client's private state: native
/// pages of their own elsewhere, or nothing to set on a phone. Not what
/// makes an entry a plugin: that is `PluginConfigScope` (an allowlist), for
/// the plugin settings page and everything that lists it.
const internalNamespaces = {
  'permission',
  'agent-preset-registry',
  'agent-default-model',
  'locale',
  'ui-theme',
  'ui-settings-account',
  'ui-settings-general',
  'llm-pi-ai',
  'llm-deepseek',
  'llm-deepseek-account',
};

/// A namespace's live settings worth a generated form: not curated, not
/// plumbing, offered by the plugin (or known to the app), with fields.
/// Whether it is a plugin at all is `PluginConfigScope.allows`'s call.
bool isPluginForm(SettingsNamespaceView view) =>
    !curatedNamespaces.contains(view.ns) &&
    !internalNamespaces.contains(view.ns) &&
    (view.autoGenerate || namespaceCopy.containsKey(view.ns)) &&
    hasFormFields(view);
