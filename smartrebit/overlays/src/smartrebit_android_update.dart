import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../common.dart' show gFFI;
import '../../models/platform_model.dart' show bind;

Future<void> showSmartRebitAndroidUpdate(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _AndroidUpdateDialog(),
    );

class _AndroidUpdateDialog extends StatefulWidget {
  const _AndroidUpdateDialog();

  @override
  State<_AndroidUpdateDialog> createState() => _AndroidUpdateDialogState();
}

class _AndroidUpdateDialogState extends State<_AndroidUpdateDialog> {
  String _version = '';
  String _message = 'Cerco aggiornamenti…';
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final result = await bind.mainGetCommon(key: 'smartrebit-check-update');
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (result.startsWith('error:')) {
          _message = 'Controllo aggiornamenti non riuscito. Riprova.';
        } else {
          _version = result;
          _message = result.isEmpty
              ? 'Smart REBIT è aggiornato.'
              : 'Smart REBIT $result è disponibile.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'Controllo aggiornamenti non riuscito. Riprova.';
      });
    }
  }

  Future<void> _install() async {
    setState(() => _busy = true);
    try {
      final allowed = await gFFI.invokeMethod('smartrebit_authorize_update');
      if (!mounted) return;
      if (!allowed) {
        setState(() => _message =
            'Autorizza Smart REBIT nelle impostazioni di Android, poi riprova.');
        return;
      }
      final cache = await getTemporaryDirectory();
      final result = await bind.mainGetCommon(
          key: 'smartrebit-download-update:$_version:${cache.path}');
      if (!mounted) return;
      if (result != 'ok') {
        setState(() => _message = result.startsWith('error:')
            ? result.substring(6)
            : 'Aggiornamento non disponibile. Riapri il controllo aggiornamenti.');
        return;
      }
      if (await gFFI.invokeMethod('smartrebit_install_update') && mounted) {
        Navigator.of(context).pop();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _message = error.message ?? 'Installazione non riuscita.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _message = 'Installazione non riuscita. Riprova.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Aggiornamento Smart REBIT'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_message),
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Chiudi'),
          ),
          if (_version.isNotEmpty)
            FilledButton(
              onPressed: _busy ? null : _install,
              child: const Text('Scarica e installa'),
            ),
        ],
      );
}
