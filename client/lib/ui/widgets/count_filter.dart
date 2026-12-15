import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';

// All or a subset, each with its count. The light pill slides under the pick
class CountFilter extends StatelessWidget {
  final String label;
  final int total;
  final String subset;
  final int count;
  final bool filtered;
  final ValueChanged<bool> onChanged;

  const CountFilter({
    super.key,
    required this.label,
    required this.total,
    required this.subset,
    required this.count,
    required this.filtered,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    Widget option(String text, int n, bool value) {
      final on = filtered == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (on) return;
              HapticFeedback.selectionClick();
              onChanged(value);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(text,
                      style: on ? Warm.countFilterOn : Warm.countFilter),
                  const SizedBox(width: 7),
                  Text('$n', style: Warm.countFilterCount),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      label: label,
      child: Container(
        margin: const EdgeInsets.only(top: 20, bottom: 6),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFFEAE5DD),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Stack(children: [
          Positioned.fill(
            child: AnimatedAlign(
              alignment:
                  filtered ? Alignment.centerRight : Alignment.centerLeft,
              duration:
                  still ? Duration.zero : const Duration(milliseconds: 240),
              curve: const Cubic(0.22, 0.74, 0.24, 1),
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Warm.groundLift,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x1C392619),
                          blurRadius: 4,
                          offset: Offset(0, 1)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(children: [
            option('All', total, false),
            option(subset, count, true),
          ]),
        ]),
      ),
    );
  }
}
