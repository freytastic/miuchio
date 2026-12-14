import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:miuchio/domain/upload/upload_item.dart';
import 'package:miuchio/domain/upload/upload_snapshot.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/providers/upload_queue_model.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:provider/provider.dart';

import 'panel.dart';
import 'upload_copy.dart';

// Closing the sheet does not cancel its app scoped queue
class UploadSheet extends StatefulWidget {
  final String batchId;
  final VoidCallback? onPickMore;
  // Lets the screen refresh before overlays are dismissed
  final Future<void> Function(String batchId)? onDismiss;

  const UploadSheet({
    super.key,
    required this.batchId,
    this.onPickMore,
    this.onDismiss,
  });

  static Future<void> show(
    BuildContext context, {
    required String batchId,
    VoidCallback? onPickMore,
    Future<void> Function(String batchId)? onDismiss,
  }) {
    // Claim before pushing so settlement cannot sweep the batch first
    final model = context.read<UploadQueueModel>();
    model.beginPresenting(batchId);
    return showPanel<void>(
      context,
      (_) => UploadSheet(
          batchId: batchId, onPickMore: onPickMore, onDismiss: onDismiss),
    ).whenComplete(() {
      model.endPresenting(batchId);
      // Any close of a finished batch with nothing left to retry does what
      // Done did, so a swipe down cannot strand its overlays
      final b = model.state.batch(batchId);
      if (b != null && b.settled && b.retryableCount == 0) {
        model.requestDismiss(batchId);
        if (onDismiss != null) unawaited(onDismiss(batchId));
      }
    });
  }

  @override
  State<UploadSheet> createState() => _UploadSheetState();
}

class _UploadSheetState extends State<UploadSheet> {
  UploadQueueModel? _model;
  bool _busy = false;
  bool _closing = false;
  bool _closeArmed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<UploadQueueModel>();
    if (identical(_model, next)) return;
    _model?.endPresenting(widget.batchId);
    _model = next;
    next.beginPresenting(widget.batchId);
  }

  @override
  void dispose() {
    _model?.endPresenting(widget.batchId);
    super.dispose();
  }

  // Close only this sheet after it becomes the current route
  void _close() {
    if (_closing) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (!route.isCurrent) {
      _armClose();
      return;
    }
    _closing = true;
    Navigator.of(context).pop();
  }

  // Arm again on a future frame without scheduling a loop
  void _armClose() {
    if (_closing || _closeArmed) return;
    _closeArmed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeArmed = false;
      if (mounted) _close();
    });
  }

  Future<void> _guarded(Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await body();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<UploadQueueModel>();
    final batchId = widget.batchId;
    final onPickMore = widget.onPickMore;
    final batch = model.state.batch(batchId);
    // Close when the batch was removed elsewhere
    if (batch == null) {
      _armClose();
      return const SizedBox.shrink();
    }
    final albumName = context.watch<AppState>().albumDisplayName(batch.albumId);

    final unprocessable = batch.unprocessableCount;
    final retryable = batch.retryableCount;
    final full = batch.storageFullCount;
    final failed = batch.failedCount;
    final all = batch.settled && batch.doneCount == batch.totalCount;
    final progress = batch.fraction;

    return PanelBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(panelTitle(batch), style: Warm.axTitle),
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(albumName ?? '', style: Warm.axBody),
          ),
          _Meter(value: progress),
          DefaultTextStyle.merge(
            style: Warm.axBase.copyWith(fontSize: 13),
            child: Row(children: [
              Text(addedOf(batch),
                  style: Warm.axBase.copyWith(
                      fontSize: 13,
                      fontVariations: const [FontVariation('wght', 590)])),
              const Spacer(),
              Text('${(progress * 100).floor()}%',
                  style: Warm.axBody.copyWith(
                      fontSize: 13,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight:
                    math.min(307, MediaQuery.sizeOf(context).height * 0.38)),
            child: Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 10),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: batch.items.length,
                itemBuilder: (_, i) => _Item(
                  index: i,
                  item: batch.items[i],
                  preview: model.preview(batch.items[i].mediaId),
                ),
              ),
            ),
          ),
          if (pauseNote(batch) != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(pauseNote(batch)!,
                  style: Warm.axBody.copyWith(fontSize: 13)),
            ),
          if (unprocessable > 0) ...[
            const SizedBox(height: 12),
            _Notice(
              headline: unprocessableHeadline(unprocessable),
              body: unprocessableBody(unprocessable),
              actionLabel: onPickMore == null ? null : 'Pick different photos',
              onAction: () {
                _close();
                onPickMore?.call();
              },
            ),
          ],
          if (full > 0) ...[
            const SizedBox(height: 12),
            _Notice(
              headline: storageFullHeadline(server: batch.serverFull),
              body: storageFullBody(full, server: batch.serverFull),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 22),
            child: PanelButton(
              retryable > 0
                  ? retryLabel(retryable)
                  : all
                      ? 'Done'
                      : 'Hide progress',
              buttonKey: const Key('upload-main'),
              onTap: _busy
                  ? null
                  : retryable > 0
                      ? () => model.retryFailed(batchId)
                      : _close,
            ),
          ),
          // Failures that never clear can still be let go
          if (failed > 0 && batch.settled)
            PanelTap(
              onTap: _busy
                  ? null
                  : () => _guarded(() => model.removeFailed(batchId)),
              child: SizedBox(
                height: 44,
                child: Center(
                  child: Text('Remove them',
                      style: Warm.axSmall.copyWith(color: Warm.axMuted)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  final double value;

  const _Meter({required this.value});

  @override
  Widget build(BuildContext context) => Container(
        height: 7,
        margin: const EdgeInsets.only(top: 22, bottom: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFE9E2D9),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 150),
          builder: (_, v, __) => FractionallySizedBox(
            widthFactor: v,
            heightFactor: 1,
            child: const ColoredBox(color: Warm.cta),
          ),
        ),
      );
}

class _Item extends StatelessWidget {
  final int index;
  final UploadItemView item;
  final Uint8List? preview;

  const _Item({required this.index, required this.item, required this.preview});

  @override
  Widget build(BuildContext context) {
    final small =
        Warm.axBase.copyWith(fontSize: 13, color: const Color(0xFF655448));
    final status = switch (item.phase) {
      UploadPhase.failed =>
        Text('Couldn’t upload', style: small.copyWith(color: Warm.axDanger)),
      UploadPhase.done => Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_rounded, size: 18, color: Color(0xFF5C5148)),
          const SizedBox(width: 5),
          Text('Added', style: small.copyWith(color: const Color(0xFF5C5148))),
        ]),
      UploadPhase.queued => Text('Waiting', style: small),
      _ => Text('${(item.fraction * 100).floor()}%',
          style: small
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
    };
    final shot = preview;
    return Container(
      constraints: const BoxConstraints(minHeight: 61),
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFEBE5DD)))),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: SizedBox.square(
            dimension: 40,
            child: shot == null
                ? const ColoredBox(color: Color(0xFFE9E2D9))
                : Image.memory(shot,
                    fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 120),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text('Photo ${index + 1}',
              style: Warm.axBase.copyWith(
                  fontVariations: const [FontVariation('wght', 530)])),
        ),
        const SizedBox(width: 12),
        status,
      ]),
    );
  }
}

// A pick that can't open, or no room
class _Notice extends StatelessWidget {
  final String headline;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _Notice({
    required this.headline,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final action = actionLabel;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      decoration: BoxDecoration(
        color: Warm.axWash,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(headline, style: Warm.axChoice.copyWith(fontSize: 14)),
          const SizedBox(height: 4),
          Text(body, style: Warm.axNote),
          if (action != null)
            Align(
              alignment: Alignment.centerRight,
              child: PanelTap(
                onTap: onAction,
                child: SizedBox(
                  height: 40,
                  child: Center(
                    child: Text(action,
                        style: Warm.axSmall.copyWith(color: Warm.cta)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
