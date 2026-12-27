import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/tree_merge.dart';
import 'support/fake_discord.dart';

Tree file(String id, [String? name]) => {'type': 'file', 'id': id, 'name': name ?? id};
Tree folder(Tree children) => {'type': 'folder', 'children': children};

/// Dosyaların kimlikleri ve yolları.
Map<String, String> paths(Tree tree, [String parent = '']) => {
  for (final MapEntry(key: name, value: node) in (tree['children'] as Tree).entries)
    if (node['type'] == 'folder') ...paths(node, '$parent$name/') else node['id']: '$parent$name',
};

/// Kendi kayıtları olan bir cihaz.
class Device {
  Map<String, Object> saved = {};
  FileSystemService tree = FileSystemService();

  Map<String, String> get files => paths(tree.fileSystem);

  Future<void> run(Future<void> Function(FileSystemService tree) body) async {
    SharedPreferences.setMockInitialValues(saved);
    await body(tree);
    final prefs = await SharedPreferences.getInstance();
    saved = {for (final key in prefs.getKeys()) key: prefs.get(key)!};
  }

  Future<void> load() => run((tree) => tree.load());

  Future<void> change(void Function(FileSystemService tree) change) => run((tree) {
    change(tree);
    return tree.save();
  });

  Future<void> restart() {
    tree = FileSystemService();
    return load();
  }
}

void main() {
  setUpAll(Logger.disableFileOutput);

  group('mergeTrees', () {
    test('biri adını değiştirirken diğeri taşırsa ikisi de uygulanır', () {
      final merged = mergeTrees(
        folder({'a': file('1', 'a'), 'docs': folder({})}),
        folder({'docs': folder({}), 'b': file('1', 'b')}),
        folder({'docs': folder({'a': file('1', 'a')})}),
      );
      expect(merged, folder({'docs': folder({'b': file('1', 'b')})}));
    });

    test('aynı isimli iki yeni dosya da kalır', () {
      final merged = mergeTrees(
        folder({}),
        folder({'a.txt': file('1', 'a.txt')}),
        folder({'a.txt': file('2', 'a.txt')}),
      );
      expect(merged, folder({'a.txt': file('2', 'a.txt'), 'a (2).txt': file('1', 'a (2).txt')}));
    });

    test('silinen klasöre diğer cihazda eklenen dosya kaybolmaz', () {
      final base = folder({'docs': folder({'a': file('1')})});
      final merged = mergeTrees(
        base,
        folder({'a': file('1')}),
        folder({'docs': folder({'a': file('1'), 'b': file('2')})}),
      );
      expect(paths(merged), {'1': 'a', '2': 'docs/b'});
    });

    test('adı değişen klasördeki silinmiş dosya geri gelmez', () {
      final merged = mergeTrees(
        folder({'x': folder({'a': file('1'), 'b': file('2')})}),
        folder({'y': folder({'a': file('1'), 'b': file('2')})}),
        folder({'x': folder({'b': file('2')})}),
      );
      expect(merged, folder({'y': folder({'b': file('2')})}));
    });

    test('yeni klasörle aynı adlı dosya birbirini ezmez', () {
      final merged = mergeTrees(
        folder({}),
        folder({'x': folder({'a': file('1')})}),
        folder({'x': file('2', 'x')}),
      );
      expect(paths(merged), {'1': 'x/a', '2': 'x (2)'});
    });

    test('değişen sıra korunur', () {
      final merged = mergeTrees(
        folder({'a': file('a'), 'b': file('b'), 'd': folder({'c': file('c')})}),
        folder({'b': file('b'), 'a': file('a'), 'd': folder({'c': file('c')})}),
        folder({
          'a': file('a'),
          'b': file('b'),
          'd': folder({'c': file('c'), 'e': file('e')}),
        }),
      );
      expect((merged['children'] as Map).keys, ['b', 'a', 'd']);
      expect(paths(merged)['e'], 'd/e');
    });

    test('rastgele değişikliklerde dosya kaybolmaz, silinen geri gelmez', () {
      for (int seed = 0; seed < 400; seed++) {
        final random = Random(seed);
        int nextId = 0;
        void edit(FileSystemService service, int count) {
          for (int i = 0; i < count; i++) {
            final folders = <List<String>>[[]];
            final items = <(List<String>, String)>[];
            void visit(List<String> path) {
              for (final name in service.listItemNames(path)) {
                items.add((path, name));
                if (service.getNodeAt([...path, name])!['type'] == 'folder') {
                  folders.add([...path, name]);
                  visit([...path, name]);
                }
              }
            }

            visit([]);
            final target = folders[random.nextInt(folders.length)];
            final name = 'abcd'[random.nextInt(4)];
            final action = items.isEmpty ? random.nextInt(2) : random.nextInt(6);
            if (action == 0) {
              service.createFile(target, service.uniqueName(target, name), '${nextId++}');
            } else if (action == 1) {
              service.createFolder(target, service.uniqueName(target, name));
            } else {
              final (path, item) = items[random.nextInt(items.length)];
              if (action == 2) service.deleteItem(path, item);
              if (action == 3) service.renameItem(path, item, service.uniqueName(path, name));
              if (action > 3) service.moveItem(path, item, target);
            }
          }
        }

        Tree copy(Tree tree) => jsonDecode(jsonEncode(tree));
        final base = FileSystemService();
        edit(base, 12);
        final local = FileSystemService()..fileSystem = copy(base.fileSystem);
        final remote = FileSystemService()..fileSystem = copy(base.fileSystem);
        edit(local, 6);
        edit(remote, 6);

        final [b, l, r] = [for (final t in [base, local, remote]) paths(t.fileSystem).keys.toSet()];
        final merged = mergeTrees(base.fileSystem, local.fileSystem, remote.fileSystem);
        final expected = {...l.intersection(r), ...l.difference(b), ...r.difference(b)};
        expect(paths(merged).keys.toSet(), expected, reason: 'seed $seed');
        // Sonucu alan taraflar aynı ağaçta buluşur.
        expect(jsonEncode(mergeTrees(remote.fileSystem, remote.fileSystem, merged)), jsonEncode(merged));
        expect(jsonEncode(mergeTrees(remote.fileSystem, merged, remote.fileSystem)), jsonEncode(merged));
      }
    });
  });

  group('iki cihaz', () {
    late FakeDiscord discord;
    late Device pc;
    late Device phone;

    setUp(() async {
      discord = FakeDiscord()..connectSettings();
      pc = Device();
      phone = Device();
      await discord.run(() async {
        await pc.change((tree) {
          tree.createFile([], 'ortak.txt', 'ortak');
          tree.createFile([], 'eski.txt', 'eski');
        });
        await phone.load();
      });
      expect(phone.files.keys, ['ortak', 'eski']);
    });

    List<dynamic> backups() => discord.messages[SettingsService.storageChannelId]!;

    test('birbirini görmeden yapılan değişiklikler birleşir', () async {
      await discord.run(() async {
        await pc.change((tree) => tree.createFile([], 'pc.txt', 'pc'));
        await phone.change((tree) {
          tree.createFile([], 'telefon.txt', 'telefon');
          tree.deleteItem([], 'eski.txt');
        });
        expect(phone.files.keys, unorderedEquals(['ortak', 'pc', 'telefon']));
        await pc.load();
      });
      expect(pc.tree.fileSystem, phone.tree.fileSystem);
      expect(discord.savedTree, phone.tree.fileSystem);
    });

    test('değişiklik yoksa yeni yedek yazılmaz', () async {
      await discord.run(() async {
        final count = backups().length;
        await pc.load();
        await phone.restart();
        expect(backups(), hasLength(count));
      });
    });

    test('aynı anda yazılan yedekler birleşir', () async {
      await discord.run(() async {
        // PC'nin yedeği, telefon kanala baktıktan sonra ve yazmadan önce gelir.
        discord.beforeBackup = () {
          final parent = backups().last.id;
          final tree = discord.savedTree!..['children']['pc.txt'] = file('pc', 'pc.txt');
          discord.addMessage(
            SettingsService.storageChannelId,
            jsonEncode({'type': 'backup', 'parents': [parent]}),
            file: utf8.encode(jsonEncode(tree)),
          );
        };
        await phone.change((tree) => tree.createFile([], 'telefon.txt', 'telefon'));
        const all = ['ortak', 'eski', 'pc', 'telefon'];
        expect(phone.files.keys, unorderedEquals(all));
        await pc.load();
        expect(pc.files.keys, unorderedEquals(all));

        // Birleşen yedekler sonradan silineni geri getirmez.
        await pc.change((tree) => tree.deleteItem([], 'telefon.txt'));
        await phone.load();
        expect(phone.files.keys, unorderedEquals(['ortak', 'eski', 'pc']));
        expect(discord.savedTree, phone.tree.fileSystem);
      });
    });

    test('son yedeği görmeden yazan cihaz diğerinin dosyasını düşürmez', () async {
      await discord.run(() async {
        final before = discord.savedTree!;
        final parent = backups().last.id;
        await phone.change((tree) => tree.createFile([], 'telefon.txt', 'telefon'));
        discord.addMessage(
          SettingsService.storageChannelId,
          jsonEncode({'type': 'backup', 'parents': [parent]}),
          file: utf8.encode(jsonEncode(before..['children']['pc.txt'] = file('pc', 'pc.txt'))),
        );
        await phone.load();
        expect(phone.files.keys, unorderedEquals(['ortak', 'eski', 'pc', 'telefon']));
        expect(discord.savedTree, phone.tree.fileSystem);
      });
    });

    test('çevrimdışı değişiklik uygulama yeniden açılınca gönderilir', () async {
      await discord.run(() async {
        discord.offline = true;
        await phone.change((tree) {
          tree.createFile([], 'telefon.txt', 'telefon');
          tree.deleteItem([], 'eski.txt');
        });
        await phone.restart();
        expect(phone.files.keys, ['ortak', 'telefon']);

        discord.offline = false;
        await pc.change((tree) => tree.renameItem([], 'ortak.txt', 'yeni.txt'));
        await phone.restart();
        expect(phone.files, {'ortak': 'yeni.txt', 'telefon': 'telefon.txt'});
        await pc.load();
        expect(pc.files, phone.files);
      });
    });

    test('önceki sürümün yedeği okunur ve sürüm yükselten cihaz onu kullanır', () async {
      await discord.run(() async {
        discord.addMessage(
          SettingsService.storageChannelId,
          '',
          file: utf8.encode(jsonEncode(folder({'v050.txt': file('v050', 'v050.txt')}))),
        );
        await pc.load();
        expect(pc.files, {'v050': 'v050.txt'});

        final count = backups().length;
        final old = Device()..saved = {'fileSystem': jsonEncode(folder({'bayat': file('bayat')}))};
        await old.restart();
        expect(old.files, {'v050': 'v050.txt'});
        expect(backups(), hasLength(count));
      });
    });

    test('kanaldaki okunamayan dosya listeyi bozmaz', () async {
      await discord.run(() async {
        discord.addMessage(SettingsService.storageChannelId, 'selam', file: utf8.encode('resim'));
        await pc.change((tree) => tree.createFile([], 'pc.txt', 'pc'));
        expect(pc.files.keys, ['ortak', 'eski', 'pc']);
        expect(discord.savedTree, pc.tree.fileSystem);
      });
    });

    test('elliden fazla yedek sonra açılan cihaz da eşitlenir', () async {
      await discord.run(() async {
        for (int i = 0; i < 60; i++) {
          await pc.change((tree) => tree.createFile([], '$i.txt', 'pc$i'));
        }
        await pc.change((tree) => tree.deleteItem([], 'eski.txt'));
        await phone.change((tree) => tree.createFile([], 'telefon.txt', 'telefon'));
        await pc.load();
      });
      expect(phone.files, hasLength(62));
      expect(phone.files.containsKey('eski'), isFalse);
      expect(pc.tree.fileSystem, phone.tree.fileSystem);
    });
  });
}
