/// 「小数字 → 这一类有几件 → 某一件放在哪」两步下钻。
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/unified/platform.dart';
import '../../core/unified/slot.dart';
import 'storage_photo_view.dart';

Future<void> showWardrobeEntriesSheet({
  required BuildContext context,
  required OutfitSlot slot,
  required List<WardrobeEntry> entries,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFFF7F7F5),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _WardrobeEntriesSheet(slot: slot, entries: entries),
  );
}

class _WardrobeEntriesSheet extends StatefulWidget {
  const _WardrobeEntriesSheet({required this.slot, required this.entries});

  final OutfitSlot slot;
  final List<WardrobeEntry> entries;

  @override
  State<_WardrobeEntriesSheet> createState() => _WardrobeEntriesSheetState();
}

class _WardrobeEntriesSheetState extends State<_WardrobeEntriesSheet> {
  WardrobeEntry? _selected;

  @override
  Widget build(BuildContext context) {
    final sel = _selected;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (sel != null)
                  IconButton(
                    onPressed: () => setState(() => _selected = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: '返回件数列表',
                  ),
                Expanded(
                  child: Text(
                    sel != null ? '这件放在哪' : '衣橱里 · ${widget.slot.label}',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                ),
                Text('${widget.entries.length} 件',
                    style: const TextStyle(fontSize: 14, color: Color(0xFFC96A45), fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 12),
            if (sel == null) ...[
              if (widget.entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Text('这一类还没有录入，点「拍一张加入」就能记下来。',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: Color(0xFF6E655C))),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: widget.entries.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final e = widget.entries[i];
                      return _EntryTile(entry: e, onTap: () => setState(() => _selected = e));
                    },
                  ),
                ),
            ] else
              _LocationDetail(entry: sel),
          ],
          ),
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.onTap});
  final WardrobeEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${entry.name}，${entry.color}，${entry.locationSummary}，点开看具体位置',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE8E6E1)),
          ),
          child: Row(
            children: [
              _EntryThumb(path: entry.imagePath),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text('${entry.color.isEmpty ? '未记颜色' : entry.color} · ${entry.locationSummary}',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Color(0xFF6E655C))),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF9A948B)),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryThumb extends StatelessWidget {
  const _EntryThumb({this.path});
  final String? path;

  @override
  Widget build(BuildContext context) {
    if (path != null && path!.isNotEmpty && File(path!).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(File(path!), width: 52, height: 52, fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _Fallback()),
      );
    }
    return _Fallback();
  }
}

class _Fallback extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: const Color(0xFFF1F0EC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE8E6E1)),
        ),
        child: const Icon(Icons.checkroom_outlined, size: 22, color: Color(0xFFB0A99E)),
      );
}

class _LocationDetail extends StatelessWidget {
  const _LocationDetail({required this.entry});
  final WardrobeEntry entry;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('房间', entry.room),
      ('家具', entry.furniture),
      ('分区', entry.zone),
      ('层 / 格', entry.layer),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8E6E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _EntryThumb(path: entry.imagePath),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text(entry.color.isEmpty ? '未记颜色' : entry.color,
                        style: const TextStyle(fontSize: 13, color: Color(0xFF6E655C))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE8E6E1)),
          const SizedBox(height: 8),
          if (entry.photoPath.isNotEmpty) ...[
            StoragePhotoView(
              photoPath: entry.photoPath,
              zones: entry.zones,
              highlightedIds: entry.zoneId.isNotEmpty ? {entry.zoneId} : const {},
            ),
            const SizedBox(height: 8),
          ],
          for (final r in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(width: 66, child: Text(r.$1, style: const TextStyle(fontSize: 14, color: Color(0xFF6E655C)))),
                  Expanded(
                    child: Text(r.$2.isEmpty ? '未记录' : r.$2,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: r.$2.isEmpty ? FontWeight.normal : FontWeight.w700,
                          color: r.$2.isEmpty ? const Color(0xFFB0A99E) : const Color(0xFF2B2622),
                        )),
                  ),
                ],
              ),
            ),
          ],
          if (entry.locationSummary == '尚未记录位置')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('可在衣橱里给这件补一个收纳位置，下次就能直接找到。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF6E655C))),
            ),
        ],
      ),
    );
  }
}
