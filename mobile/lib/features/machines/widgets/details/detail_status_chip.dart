import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';

/// Small status chip shown near the machine name in the header. The
/// caller supplies the state colors so ON is green, OFF is red and
/// unknown is neutral — identical mapping to the hero card.
class DetailStatusChip extends StatelessWidget {
  final String label;
  final Color foreground;
  final Color background;

  const DetailStatusChip({
    super.key,
    required this.label,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: foreground,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: MachineDetailText.chip(
                Theme.of(context).textTheme.bodySmall,
              ).copyWith(color: foreground),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
