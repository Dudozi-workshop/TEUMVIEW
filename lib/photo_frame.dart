import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

class FrameAlbum {
  static const marker = 'teumview:album:1:';
  static const maxPhotos = 24;
  static String encode(List<String> paths) => marker + jsonEncode(paths);
  static List<String> read(String raw) {
    if (!raw.startsWith(marker)) return raw.isEmpty ? [] : [raw];
    final list = jsonDecode(raw.substring(marker.length));
    if (list is! List ||
        list.length > maxPhotos ||
        list.any((p) => p is! String || p.isEmpty)) {
      throw const FormatException('Invalid photo album');
    }
    return list.cast<String>();
  }
}

class PhotoFrame extends StatefulWidget {
  const PhotoFrame({
    super.key,
    required this.raw,
    required this.now,
    this.design = 'full',
    required this.save,
    required this.editing,
  });
  final String raw;
  final DateTime now;

  /// 'full' (edge to edge), 'mat' (inner margin + hairline) or
  /// 'caption' (hairline and a small date/count strip below). The
  /// caption uses only today's date and the album position; photo
  /// metadata is never read.
  final String design;
  final Future<void> Function(String) save;
  final bool editing;
  @override
  State<PhotoFrame> createState() => _PhotoFrameState();
}

class _PhotoFrameState extends State<PhotoFrame> {
  final random = Random();
  List<String> album = [];
  String? current;
  final remaining = <String>[];
  late DateTime switched;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    try {
      album = FrameAlbum.read(widget.raw);
    } on FormatException {
      album = [];
    }
    remaining.clear();
    current = null;
    advance();
  }

  void advance() {
    if (remaining.isEmpty) {
      remaining.addAll(album);
      remaining.shuffle(random);
      if (remaining.length > 1 && remaining.last == current) {
        final last = remaining.removeLast();
        remaining.insert(0, last);
      }
    }
    current = remaining.isEmpty ? null : remaining.removeLast();
    switched = widget.now;
  }

  @override
  void didUpdateWidget(PhotoFrame old) {
    super.didUpdateWidget(old);
    if (old.raw != widget.raw) {
      load();
    } else if (!widget.editing &&
        album.length > 1 &&
        widget.now.difference(switched) >= const Duration(minutes: 1)) {
      advance();
    }
  }

  Future<void> choose() async {
    if (busy) return;
    setState(() => busy = true);
    final copies = <File>[];
    try {
      final images = await ImagePicker().pickMultiImage(
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 86,
        limit: FrameAlbum.maxPhotos,
      );
      if (images.isEmpty || !mounted) return;
      if (images.length > FrameAlbum.maxPhotos)
        throw const FormatException('Too many photos');
      final dir = await getApplicationDocumentsDirectory();
      final batch = DateTime.now().microsecondsSinceEpoch;
      for (final image in images) {
        final dest = File('${dir.path}/photo_frame_${batch}_${copies.length}');
        copies.add(dest);
        await image.saveTo(dest.path);
      }
      if (!mounted) throw StateError('Card closed');
      await widget.save(FrameAlbum.encode([for (final f in copies) f.path]));
    } catch (_) {
      for (final f in copies) {
        if (await f.exists()) await f.delete();
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('사진을 저장하지 못했어요. 최대 24장까지 선택해 주세요.')),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> options() async {
    if (album.isEmpty) {
      await choose();
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('사진 액자'),
              subtitle: Text(
                album.length > 1 ? '${album.length}장 · 1분마다 무작위 전환' : '사진 1장',
              ),
            ),
            if (album.length > 1)
              ListTile(
                leading: const Icon(Icons.shuffle),
                title: const Text('다음 사진'),
                onTap: () => Navigator.pop(ctx, 'next'),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('갤러리에서 다시 선택'),
              onTap: () => Navigator.pop(ctx, 'pick'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'next') setState(advance);
    if (action == 'pick') await choose();
  }

  @override
  Widget build(BuildContext context) {
    final path = current;
    final theme = Theme.of(context);
    Widget empty() => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.image_outlined,
                  size: 28, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              const Text('갤러리에서 사진 선택'),
            ]),
          ),
        );
    Widget photo({required bool countPill}) => Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(path!),
              fit: BoxFit.cover,
              cacheWidth: 1280,
              errorBuilder: (_, __, ___) => const Center(
                child: FittedBox(child: Text('사진을 다시 선택해 주세요')),
              ),
            ),
            if (countPill && album.length > 1)
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(140),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('${album.length}장',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
          ],
        );
    Widget face;
    if (path == null) {
      face = SizedBox.expand(child: empty());
    } else if (widget.design == 'mat') {
      // Paper-photo quiet: inner margin and one hairline, no pill.
      face = Padding(
        padding: const EdgeInsets.all(14),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
                color: theme.colorScheme.onSurface.withValues(alpha: .28)),
          ),
          padding: const EdgeInsets.all(6),
          child: ClipRect(child: photo(countPill: false)),
        ),
      );
    } else if (widget.design == 'caption') {
      final at = album.indexOf(path) + 1;
      final caption = album.length > 1
          ? '${widget.now.month}월 ${widget.now.day}일 · $at / ${album.length}'
          : '${widget.now.month}월 ${widget.now.day}일';
      face = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ClipRect(child: photo(countPill: false))),
          Container(
              height: 1,
              color: theme.colorScheme.onSurface.withValues(alpha: .22)),
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Row(children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 8),
              Text(caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        ],
      );
    } else {
      // 'full': the confirmed face, photo edge to edge.
      face = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.expand(child: photo(countPill: true)),
      );
    }
    return Semantics(
      button: !widget.editing,
      label: '사진 액자',
      child: InkWell(
        onTap: widget.editing || busy ? null : options,
        child: face,
      ),
    );
  }
}
