import 'dart:convert';
import 'dart:io';

import 'package:noemt_m3e/noemt_m3e.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:workmanager/workmanager.dart';
import 'package:video_player/video_player.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

import 'backup.dart';
import 'l10n/messages.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Workmanager().initialize(background);
  // Photo API keys are scoped to this server and never sent to account services.
  final theme = AccountThemeController(
    headers: () => null,
    fallbackSeed: const Color(0xff195e50),
  );
  await theme.start();
  runApp(
    AccountThemeBuilder(
      controller: theme,
      builder: (context, light, dark, mode) => MaterialApp(
        title: 'noTV Photos',
        theme: light,
        darkTheme: dark,
        themeMode: mode,
        builder: M3eScale.wrap,
        home: const Home(),
      ),
    ),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _Home();
}

class _Home extends State<Home> {
  final server = TextEditingController(text: 'https://photos.noemt.dev'),
      keyText = TextEditingController();
  Photos? api;
  bool busy = false, wifi = true, auto = false;
  String? message;
  String language = Platform.localeName.split('_').first;
  final List<dynamic> entries = [];
  int total = 0, pending = 0, checked = 0;
  bool connected = false;
  String t(String id) => (language == 'ru' ? ru : language == 'de' ? de : en)[id]!;
  @override
  void initState() {
    super.initState();
    run(() async {
      api = await Photos.read();
      wifi = await prefs.getBool('wifi') ?? true;
      auto = await prefs.getBool('auto') ?? false;
      if (api != null) await load();
    });
  }

  @override
  void dispose() {
    server.dispose();
    keyText.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
      checked = 0;
    });
    try {
      await fn();
    } catch (_) {
      message = 'error';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load({bool append = false}) async {
    final info = await api!.call('photos/status');
    final data = await api!.call(
      'photos/feed?offset=${append ? entries.length : 0}',
    );
    language = info['language'] ?? language;
    pending = info['pending'];
    connected = info['connected'] == true && info['blocked'] != true;
    if (!append) entries.clear();
    entries.addAll(data['items']);
    total = data['total'];
  }

  Future<void> login() async {
    final photos = Photos(serverOrigin(server.text), keyText.text.trim());
    await photos.call('users/me');
    await vault.write(
      key: 'connection',
      value: jsonEncode([photos.origin, photos.key]),
    );
    keyText.clear();
    api = photos;
    await load();
  }

  Future<void> logout() async {
    await vault.delete(key: 'connection');
    await prefs.remove('albums');
    await prefs.remove('auto');
    await Workmanager().cancelAll();
    api = null;
    auto = false;
    entries.clear();
    imageCache.clear();
    imageCache.clearLiveImages();
  }

  Future<void> albums() async {
    if (!(await PhotoManager.requestPermissionExtend()).hasAccess) {
      message = 'denied';
      return;
    }
    final list = await PhotoManager.getAssetPathList(type: RequestType.common);
    final selected = (await prefs.getStringList('albums') ?? []).toSet();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(t('albums')),
          content: SizedBox(
            width: 360,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final a in list)
                  CheckboxListTile(
                    title: Text(a.name),
                    value: selected.contains(a.id),
                    onChanged: (v) => update(() {
                      if (v == true) {
                        selected.add(a.id);
                      } else {
                        selected.remove(a.id);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('done')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await prefs.setStringList('albums', selected.toList());
  }

  Future<void> schedule() async {
    await prefs.setBool('wifi', wifi);
    await prefs.setBool('auto', auto);
    if (Platform.isAndroid) {
      await Workmanager().cancelByUniqueName(task);
      if (auto) {
        await Workmanager().registerPeriodicTask(
          task,
          task,
          frequency: const Duration(hours: 2),
          constraints: Constraints(
            networkType: wifi ? NetworkType.unmetered : NetworkType.connected,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = api;
    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.all(10),
          child: Image.asset('assets/brand/app_icon.png'),
        ),
        title: const Text('noTV Photos'),
        actions: client == null
            ? null
            : [
                IconButton(
                  tooltip: t('retry'),
                  icon: const Icon(Icons.refresh),
                  onPressed: busy ? null : () => run(load),
                ),
                IconButton(
                  tooltip: t('logout'),
                  icon: const Icon(Icons.logout),
                  onPressed: busy ? null : () => run(logout),
                ),
              ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(18),
                  sliver: SliverList.list(
                    children: [
                      if (busy) const LinearProgressIndicator(),
                      if (message != null) Text(t(message!)),
                      if (client == null) ...[
                        const SizedBox(height: 32),
                        const Center(
                          child: M3eShapeAvatar(
                            size: 100,
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 46,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          t('welcome'),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(t('instructions')),
                        const SizedBox(height: 24),
                        TextField(
                          controller: server,
                          decoration: InputDecoration(labelText: t('server')),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: keyText,
                          autocorrect: false,
                          obscureText: true,
                          decoration: InputDecoration(labelText: t('key')),
                          onSubmitted: (_) => run(login),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: busy ? null : () => run(login),
                          child: Text(t('login')),
                        ),
                      ] else ...[
                        Card.filled(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Row(
                              children: [
                                M3eShapeAvatar(
                                  size: 52,
                                  child: Icon(
                                    !connected
                                        ? Icons.cloud_off
                                        : pending > 0
                                        ? Icons.cloud_upload_outlined
                                        : Icons.cloud_done_outlined,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        !connected
                                            ? t('paused')
                                            : pending > 0
                                            ? '${t("queued")} · $pending'
                                            : t('ready'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                      Text('${t("files")} · $total'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (entries.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(t('empty')),
                          ),
                        M3eListGroup(
                          margin: EdgeInsets.zero,
                          children: [
                            SwitchListTile(
                              title: Text(t('wifi')),
                              value: wifi,
                              onChanged: busy
                                  ? null
                                  : (v) => run(() async {
                                      wifi = v;
                                      await schedule();
                                    }),
                            ),
                            SwitchListTile(
                              title: Text(t('background')),
                              value: auto,
                              onChanged: busy
                                  ? null
                                  : (v) => run(() async {
                                      auto = v;
                                      await schedule();
                                    }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          runSpacing: 8,
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: busy ? null : () => run(albums),
                              child: Text(t('albums')),
                            ),
                            FilledButton(
                              onPressed: !connected || busy
                                  ? null
                                  : () => run(() async {
                                      await client.backup((n) {
                                        if (mounted) {
                                          setState(() => checked = n);
                                        }
                                      });
                                      await load();
                                    }),
                              child: Text(t('backup')),
                            ),
                          ],
                        ),
                        if (checked > 0) Text('${t("files")} · $checked'),
                      ],
                    ],
                  ),
                ),
                if (client != null)
                  SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 190,
                          mainAxisSpacing: 3,
                          crossAxisSpacing: 3,
                        ),
                    itemCount: entries.length,
                    itemBuilder: (context, i) {
                      final e = entries[i], id = e['id'];
                      return InkWell(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Viewer(client, e, t),
                          ),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.network(
                              client.url('assets/$id/thumbnail'),
                              headers: client.headers,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.broken_image_outlined),
                            ),
                            if (e['type'] == 'VIDEO')
                              const Center(
                                child: Icon(
                                  Icons.play_circle_fill,
                                  color: Colors.white,
                                ),
                              ),
                            if (e['verified'] != true)
                              Align(
                                alignment: Alignment.bottomRight,
                                child: Tooltip(
                                  message: t('queued'),
                                  child: const Icon(
                                    Icons.cloud_upload,
                                    color: Colors.amber,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                if (client != null && entries.length < total)
                  SliverToBoxAdapter(
                    child: TextButton(
                      onPressed: busy
                          ? null
                          : () => run(() => load(append: true)),
                      child: Text(t('more')),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Viewer extends StatefulWidget {
  final Photos api;
  final Map<String, dynamic> item;
  final String Function(String) t;
  const Viewer(this.api, this.item, this.t, {super.key});
  @override
  State<Viewer> createState() => _Viewer();
}

class _Viewer extends State<Viewer> {
  VideoPlayerController? player;
  bool error = false;
  String get base => 'assets/${widget.item["id"]}';
  @override
  void initState() {
    super.initState();
    if (widget.item['type'] == 'VIDEO') {
      player = VideoPlayerController.networkUrl(
        Uri.parse(widget.api.url('$base/original')),
        httpHeaders: widget.api.headers,
      );
      player!
          .initialize()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((_) {
            if (mounted) setState(() => error = true);
          });
    }
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  Future<void> save() async {
    var msg = 'saved';
    try {
      final dir = await getApplicationDocumentsDirectory();
      final name = widget.item['originalFileName'].toString().replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final file = File('${dir.path}/${widget.item["id"]}-$name');
      final req =
          http.Request('GET', Uri.parse(widget.api.url('$base/original')))
            ..followRedirects = false
            ..headers.addAll(widget.api.headers);
      final res = await req.send();
      if (res.statusCode != 200) throw const HttpException('Download');
      final tmp = File('${file.path}.part');
      await res.stream.pipe(tmp.openWrite());
      await tmp.rename(file.path);
    } catch (_) {
      msg = 'error';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(widget.t(msg))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item['originalFileName']),
        actions: [
          IconButton(
            onPressed: save,
            tooltip: widget.t('save'),
            icon: const Icon(Icons.download),
          ),
        ],
      ),
      body: Center(
        child: error
            ? Text(widget.t('error'))
            : p == null
            ? InteractiveViewer(
                child: Image.network(
                  widget.api.url('$base/thumbnail?size=preview'),
                  headers: widget.api.headers,
                ),
              )
            : !p.value.isInitialized
            ? const CircularProgressIndicator()
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: AspectRatio(
                      aspectRatio: p.value.aspectRatio,
                      child: VideoPlayer(p),
                    ),
                  ),
                  VideoProgressIndicator(p, allowScrubbing: true),
                  IconButton(
                    onPressed: () async {
                      if (p.value.isPlaying) {
                        await p.pause();
                      } else {
                        await p.play();
                      }
                      if (mounted) setState(() {});
                    },
                    icon: Icon(
                      p.value.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
