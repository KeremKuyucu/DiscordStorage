import 'dart:convert';
import 'package:flutter/foundation.dart';

typedef Tree = Map<String, dynamic>;

/// Dosyanın ağaçtaki yeri ve kaydı (JSON).
typedef _File = ({String folder, String name, String node});

/// İki cihazın aynı [base] ağacında ayrı ayrı yaptığı değişiklikleri birleştirir.
///
/// Dosyalar kimliklerinden tanınır; biri adını değiştirirken diğeri taşırsa ikisi
/// de uygulanır. İkisi aynı şeyi değiştirdiyse [remote] geçerlidir. Bir cihazda
/// silinen dosya geri gelmez.
Tree mergeTrees(Tree base, Tree local, Tree remote) {
  final baseJson = jsonEncode(base);
  final localJson = jsonEncode(local);
  final remoteJson = jsonEncode(remote);
  if (localJson == baseJson) return jsonDecode(remoteJson);
  if (remoteJson == baseJson || remoteJson == localJson) return jsonDecode(localJson);

  final b = _Contents(base);
  final l = _Contents(local);
  final r = _Contents(remote);
  final merged = _newFolder();

  for (final folder in {...r.folders, ...l.folders}) {
    final exists = _pick(
      b.folders.contains(folder),
      l.folders.contains(folder),
      r.folders.contains(folder),
    );
    if (exists) _folderAt(merged, folder);
  }

  final files = <_File>[];
  for (final id in {...r.files.keys, ...l.files.keys}) {
    final before = b.files[id];
    final here = l.files[id];
    final there = r.files[id];
    if (before == null) {
      files.add(there ?? here!);
    } else if (here != null && there != null) {
      files.add((
        folder: _pick(before.folder, here.folder, there.folder),
        name: _pick(before.name, here.name, there.name),
        node: _pick(before.node, here.node, there.node),
      ));
    }
  }
  // Silinen bir klasöre diğer cihazda dosya eklenmiş olabilir; klasör geri gelir.
  for (final file in files) {
    _folderAt(merged, file.folder);
  }
  for (final file in files) {
    final Tree children = _folderAt(merged, file.folder)['children'];
    final name = uniqueNameIn(children, file.name);
    final Tree node = jsonDecode(file.node);
    if (name != file.name && node.containsKey('name')) node['name'] = name;
    children[name] = node;
  }

  _sort(merged, base, local, remote);
  return merged;
}

/// [name] kullanılıyorsa "ad (2).uzantı" biçiminde boş bir ad bulur.
String uniqueNameIn(Map children, String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  var candidate = name;
  for (int i = 2; children.containsKey(candidate); i++) {
    candidate = '$stem ($i)$extension';
  }
  return candidate;
}

/// Ağacın düz listesi. Klasörler, yollarının JSON'u ile gösterilir.
class _Contents {
  final Set<String> folders = {};
  final Map<String, _File> files = {};

  _Contents(Tree root) {
    _add(root, const []);
  }

  void _add(Tree folder, List<String> path) {
    final key = jsonEncode(path);
    folders.add(key);
    for (final MapEntry(key: name, value: node) in (folder['children'] as Tree).entries) {
      final itemPath = [...path, name];
      if (node['type'] == 'folder') {
        _add(node, itemPath);
        continue;
      }
      var id = '${node['id'] ?? jsonEncode(itemPath)}';
      while (files.containsKey(id)) {
        id = '$id+';
      }
      files[id] = (folder: key, name: name, node: jsonEncode(node));
    }
  }
}

T _pick<T>(T base, T local, T remote) => remote == base ? local : remote;

Tree _newFolder() => {'type': 'folder', 'children': <String, dynamic>{}};

/// [path] klasörü; yoksa üst klasörleriyle birlikte oluşturulur.
Tree _folderAt(Tree root, String path) {
  var folder = root;
  for (final String name in jsonDecode(path)) {
    folder = (folder['children'] as Tree).putIfAbsent(name, _newFolder);
  }
  return folder;
}

/// Sırayı yalnızca bu cihaz değiştirdiyse onun sırası, yoksa [remote] geçerlidir.
void _sort(Tree folder, Tree? base, Tree? local, Tree? remote) {
  List<String> names(Tree? folder) => [...?(folder?['children'] as Tree?)?.keys];
  Tree? childOf(Tree? folder, String name) {
    final child = folder?['children'][name];
    return child?['type'] == 'folder' ? child : null;
  }

  final Tree children = folder['children'];
  final onlyLocalChanged = listEquals(names(base), names(remote));
  final order = {
    ...names(onlyLocalChanged ? local : remote),
    ...names(onlyLocalChanged ? remote : local),
    ...children.keys,
  };
  folder['children'] = <String, dynamic>{
    for (final name in order)
      if (children.containsKey(name)) name: children[name],
  };
  for (final MapEntry(key: name, value: child) in children.entries) {
    if (child['type'] != 'folder') continue;
    _sort(child, childOf(base, name), childOf(local, name), childOf(remote, name));
  }
}
