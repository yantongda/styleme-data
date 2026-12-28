/// 「就穿这套 / OK」后的明细页：这一身的总览 + 每件主图/微距特写 + 60 维核心标签 + 就地换一件。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/unified/controller.dart';
import '../core/unified/generated_asset_manifest.dart';
import '../core/unified/slot.dart';
import '../core/unified/trend_recommender.dart';
import '../providers/unified_provider.dart';

class UnifiedOutfitDetailScreen extends ConsumerStatefulWidget {
  const UnifiedOutfitDetailScreen({super.key, this.controller});

  final UnifiedOutfitController? controller;

  @override
  ConsumerState<UnifiedOutfitDetailScreen> createState() =>
      _UnifiedOutfitDetailScreenState();
}

class _UnifiedOutfitDetailScreenState
    extends ConsumerState<UnifiedOutfitDetailScreen> {
  OutfitSlot? _candidatesFor;

  @override
  Widget build(BuildContext context) {
    final c = (widget.controller ?? ref.watch(unifiedControllerProvider))!;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F5),
      appBar: AppBar(
        title: const Text('这一身明细', style: TextStyle(fontWeight: FontWeight.w700)),
        backgroundColor: const Color(0xFFF7F7F5),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: c,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                      if (c.wearCountToday > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('今天已确认 ${c.wearCountToday} 次',
                              style: const TextStyle(fontSize: 12, color: Color(0xFFC96A45))),
                        ),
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
                if (c.laundryDue) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFBEDE5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF0CBB8)),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(c.laundryHint,
                            style: const TextStyle(fontSize: 14, color: Color(0xFF8E4729)))),
                        TextButton(
                          onPressed: c.markLaundryDone,
                          child: const Text('已洗好', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                for (final slot in OutfitSlot.values) ...[
                  _DetailItem(
                    slot: slot,
                    option: c.optionOf(slot),
                    candidates: trendCandidatesFor(slot, c.state),
                    currentLabel: c.optionOf(slot).label,
                    expanded: _candidatesFor == slot,
                    onToggle: () => setState(() {
                      _candidatesFor = _candidatesFor == slot ? null : slot;
                    }),
                    onPick: (index) {
                      c.selectOption(slot, c.catalog[slot]!.options.indexOf(
                          trendCandidatesFor(slot, c.state)[index].option));
                      setState(() => _candidatesFor = null);
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 8),
                FilledButton(
                onPressed: () {
                  c.confirm();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已记入今天穿过 · 第 ${c.wearCountToday} 次')),
                    );
                  }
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
      ),
    );
  }
}

class _DetailItem extends StatelessWidget {
  const _DetailItem({
    required this.slot,
    required this.option,
    required this.candidates,
    required this.currentLabel,
    required this.expanded,
    required this.onToggle,
    required this.onPick,
  });

  final OutfitSlot slot;
  final OutfitOption option;
  final List<TrendCandidate> candidates;
  final String currentLabel;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final labels =
        (option.code != null ? kAuthorizedCoreLabels[option.code] : null) ??
            const <String>[];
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
                  child: Image.asset(option.detailAssetPath!,
                      width: 56, height: 56, fit: BoxFit.cover),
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
                        style: const TextStyle(
                            fontSize: 14,
                            color: Color(0xFFC96A45),
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              TextButton(
                onPressed: onToggle,
                child: Text(expanded ? '收起' : '换一件',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (expanded) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0xFFE8E6E1)),
            const SizedBox(height: 10),
            Text('按当前流行给你挑了 ${candidates.length} 件 · 只为这一格换',
                style: const TextStyle(fontSize: 13, color: Color(0xFF6E655C))),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < candidates.length; i++)
                  Expanded(
                    child: GestureDetector(
                      onTap: () => onPick(i),
                      child: _CandidateTile(
                        candidate: candidates[i],
                        selected: candidates[i].option.label == currentLabel,
                      ),
                    ),
                  ),
              ],
            ),
            if (candidates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(candidates.first.reason,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFC96A45))),
            ],
          ],
          if (labels.isNotEmpty && !expanded) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final l in labels) _Tag(l)]),
          ],
        ],
      ),
    );
  }
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({required this.candidate, required this.selected});
  final TrendCandidate candidate;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFFBEDE5) : const Color(0xFFF7F7F5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected ? const Color(0xFFC96A45) : const Color(0xFFE8E6E1),
          width: selected ? 2 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Thumb(asset: candidate.option.assetPath, option: candidate.option, size: 56),
          const SizedBox(height: 4),
          Text(candidate.option.label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
          Text(candidate.trend, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Color(0xFFC96A45))),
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
