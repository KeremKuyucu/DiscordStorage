import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';

Map<String, dynamic> file(String id) => {'type': 'file', 'id': id, 'name': id};
Map<String, dynamic> folder(Map<String, dynamic> children) => {
  'type': 'folder',
  'children': children,
};

void main() {
  setUpAll(Logger.disableFileOutput);

  FileSystemService tree(Map<String, dynamic> children) =>
      FileSystemService()..fileSystem = jsonDecode(jsonEncode(folder(children)));

  test('boş ağaca dosya eklenir', () {
    final service = FileSystemService()..createFile([], 'a.txt', '1');
    expect(service.listItemNames([]), ['a.txt']);
  });

  test('klasör kendi içine veya alt klasörüne taşınmaz', () {
    final children = {
      'photos': folder({'2026': folder({'cat.jpg': file('1')})}),
    };
    final service = tree(children);
    expect(service.moveItem([], 'photos', ['photos']), isFalse);
    expect(service.moveItem([], 'photos', ['photos', '2026']), isFalse);
    expect(service.fileSystem, folder(children));
  });

  test('taşıma aynı isimli öğenin üzerine yazmaz', () {
    final children = {
      'docs': folder({'a.txt': file('old')}),
      'a.txt': file('new'),
    };
    final service = tree(children);
    expect(service.moveItem([], 'a.txt', ['docs']), isFalse);
    expect(service.fileSystem, folder(children));
  });

  test('geçerli taşıma çalışır', () {
    final service = tree({'docs': folder({}), 'a.txt': file('1')});
    expect(service.moveItem([], 'a.txt', ['docs']), isTrue);
    expect(service.fileSystem, folder({'docs': folder({'a.txt': file('1')})}));
    expect(service.moveItem(['docs'], 'a.txt', []), isTrue);
    expect(service.listItemNames([]), ['docs', 'a.txt']);
  });

  test('silinen klasörün aynı isimli dosyaları kaybolmaz', () {
    final service = tree({
      'docs': folder({'a.txt': file('1'), 'docs': file('2')}),
      'a.txt': file('3'),
    })..deleteItem([], 'docs');
    final children = service.fileSystem['children'] as Map;
    expect(children.map((name, item) => MapEntry(name, item['id'])), {
      'a.txt': '3',
      'a (2).txt': '1',
      'docs': '2',
    });
  });

  test('uniqueName uzantıyı korur', () {
    final service = tree({
      'a.txt': file('1'),
      'a (2).txt': file('2'),
      '.env': file('3'),
    });
    expect(service.uniqueName([], 'a.txt'), 'a (3).txt');
    expect(service.uniqueName([], '.env'), '.env (2)');
    expect(service.uniqueName([], 'b.txt'), 'b.txt');
  });
}
