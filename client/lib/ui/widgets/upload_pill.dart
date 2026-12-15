import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:miuchio/ui/providers/upload_queue_model.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:provider/provider.dart';

import 'upload_copy.dart';
import 'upload_sheet.dart';

// Keeps app scoped uploads reachable outside the album screen
class UploadPill extends StatelessWidget {
  // The open album's hooks, offered only for that album's own batch so a
  // replacement pick can never land in another album
  final String? albumId;
  final VoidCallback? onPickMore;
  final Future<void> Function(String batchId)? onDismiss;

  const UploadPill({super.key, this.albumId, this.onPickMore, this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<UploadQueueModel>();
    // Failed batches stay reachable for retry or removal
    final live = model.state.batches
        .where((b) => !b.settled || b.failedCount > 0)
        .toList();
    if (live.isEmpty) return const SizedBox.shrink();
    final batch = live.last;
    final retry = batch.failedCount;
    final here = albumId != null && batch.albumId == albumId;
    final style = Warm.axBase.copyWith(
        fontSize: 16,
        fontVariations: const [FontVariation('wght', 570)],
        fontFeatures: const [FontFeature.tabularFigures()]);

    return Semantics(
      button: true,
      label: 'Upload details',
      child: PressableScale(
        onTap: () => UploadSheet.show(context,
            batchId: batch.batchId,
            onPickMore: here ? onPickMore : null,
            onDismiss: here ? onDismiss : null),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
          decoration: BoxDecoration(
            color: Warm.panel,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: Warm.shadow(0.10), blurRadius: 12)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (retry > 0)
                const Icon(Icons.refresh_rounded, size: 16, color: Warm.ink)
              else
                TweenAnimationBuilder<double>(
                  tween: Tween(end: batch.fraction),
                  duration: const Duration(milliseconds: 150),
                  builder: (_, v, __) => CustomPaint(
                      size: const Size.square(18), painter: _Ring(v)),
                ),
              const SizedBox(width: 9),
              Text(
                  retry > 0
                      ? pillRetry(retry)
                      : '${batch.doneCount} of ${batch.totalCount}',
                  style: style),
            ],
          ),
        ),
      ),
    );
  }
}

// A conic fill inside a ring mask: the inner 45% of the corner radius is cut
class _Ring extends CustomPainter {
  final double value;

  const _Ring(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2;
    final inner = size.width / 2 * 1.4142 * 0.465;
    final stroke = outer - inner;
    final r = inner + stroke / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(c, r, paint..color = const Color(0xFFDFD8CD));
    if (value <= 0) return;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2,
        2 * math.pi * value.clamp(0.0, 1.0), false, paint..color = Warm.cta);
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value;
}
