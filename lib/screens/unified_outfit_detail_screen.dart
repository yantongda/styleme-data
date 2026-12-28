/// 「就穿这套 / OK」后的明细页：这一身的总览 + 每件主图/微距特写 + 60 维核心标签。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/unified/controller.dart';
import '../core/unified/generated_asset_manifest.dart';
import '../core/unified/slot.dart';
import '../providers/unified_provider.dart';

class UnifiedOutfitDetailScreen extends ConsumerWidget {
  const UnifiedOutfitDetailScreen({super.key, this.controller});

  final UnifiedOutfitController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = (controller ?? ref.watch(unifiedControllerProvider))!;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F5),
      appBar: AppBar(
        title: const Text('这一身明细', style: TextStyle(fontWeight: FontWeight.w700)),
        backgroundColor: const Color(0xFFF7F7F5),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 总览：按身体顺序的授权主图横排 + 搭配摘要
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE8E6E1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('按你点头定下的这一身',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('${OutfitSlot.values.length} 个部位 · ${c.ownedCategoryCount} 类你衣橱里有货',
                        style: const TextStyle(fontSize: 14, color: Color(0xFF6E655C))),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 92,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: OutfitSlot.values.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final slot = OutfitSlot.values[i];
                          final opt = c.optionOf(slot);
                          return _Thumb(asset: opt.assetPath, option: opt, size: 92);
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              for (final slot in OutfitSlot.values) ...[
                _DetailItem(
                  slot: slot,
                  option: c.optionOf(slot),
                  onChange: () {
                    c.requestCandidate(slot);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () {
                  c.confirm();
                  Navigator.of(context).pop();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFC96A45),
                  minimumSize: const Size.fromHeight(54),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: const Text('就穿这套', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailItem extends StatelessWidget {
  const _DetailItem({required this.slot, required this.option, required this.onChange});

  final OutfitSlot slot;
  final OutfitOption option;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final labels = (option.code != null ? kAuthorizedCoreLabels[option.code] : null) ?? const <String>[];
    return Container(
      padding: const EdgeInsets.all(12),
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
              _Thumb(asset: option.assetPath, option: option, size: 68),
              const SizedBox(width: 8),
              if (option.detailAssetPath != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(option.detailAssetPath!, width: 56, height: 56, fit: BoxFit.cover),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${slot.label} · ${option.label}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('衣橱里有 ${option.countInWardrobe} 件',
                        style: const TextStyle(fontSize: 14, color: Color(0xFFC96A45), fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              TextButton(
                onPressed: onChange,
                child: const Text('换一件', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (labels.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final l in labels) _Tag(l)],
            ),
          ],
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F2EE),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF5A554E))),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.asset, required this.option, required this.size});
  final String? asset;
  final OutfitOption option;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: asset != null
          ? Image.asset(asset!, width: size, height: size, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => ColoredBox(
                color: Color(option.colorValue),
                child: SizedBox(width: size, height: size),
              ))
          : ColoredBox(
              color: Color(option.colorValue),
              child: SizedBox(width: size, height: size),
            ),
    );
  }
}
