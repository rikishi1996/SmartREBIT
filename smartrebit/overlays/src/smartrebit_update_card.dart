import 'package:flutter/material.dart';

class SmartRebitUpdateCard extends StatelessWidget {
  const SmartRebitUpdateCard({
    super.key,
    required this.version,
    required this.onUpdate,
    required this.onDismiss,
  });

  final String version;
  final VoidCallback onUpdate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = BorderRadius.circular(8);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: shape,
        child: InkWell(
          borderRadius: shape,
          onTap: onUpdate,
          canRequestFocus: false,
          excludeFromSemantics: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text('Smart REBIT $version è disponibile.')),
                  IconButton(
                    tooltip: 'Chiudi avviso',
                    onPressed: onDismiss,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ]),
                FilledButton.icon(
                  onPressed: onUpdate,
                  icon: const Icon(Icons.system_update_alt, size: 16),
                  label: const Text('Aggiorna'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
