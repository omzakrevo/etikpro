import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Mises à jour automatiques (Android).
///
/// Le fichier `maj/update.json` du dépôt public etikpro-licences décrit la
/// dernière version publiée :
/// {
///   "version": "1.4.1", "build": 7,
///   "notes": "…", "obligatoire": false,
///   "apk": { "arm64-v8a": "https://…", "armeabi-v7a": "https://…", "universel": "https://…" },
///   "sha256": { "arm64-v8a": "…", … }
/// }
class AppUpdate {
  final String version;
  final int build;
  final String notes;
  final bool mandatory;
  final String url;
  final String? sha256;
  AppUpdate(this.version, this.build, this.notes, this.mandatory, this.url, this.sha256);
}

class Updater {
  Updater._();
  static final I = Updater._();

  static const manifestUrl =
      'https://raw.githubusercontent.com/omzakrevo/etikpro-licences/main/maj/update.json';

  String currentVersion = '';
  int currentBuild = 0;
  bool _checkedThisSession = false;

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> loadCurrent() async {
    if (currentBuild > 0) return;
    final info = await PackageInfo.fromPlatform();
    currentVersion = info.version;
    // Les APK séparés par processeur ajoutent 1000 × n° d'ABI au versionCode.
    currentBuild = (int.tryParse(info.buildNumber) ?? 0) % 1000;
  }

  /// Retourne la mise à jour disponible, ou null si l'application est à jour.
  Future<AppUpdate?> check() async {
    await loadCurrent();
    final res = await http
        .get(Uri.parse('$manifestUrl?t=${DateTime.now().millisecondsSinceEpoch ~/ 60000}'))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) throw Exception('Serveur de mises à jour injoignable (${res.statusCode})');
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final build = (j['build'] as num?)?.toInt() ?? 0;
    if (build <= currentBuild) return null;
    final apks = Map<String, dynamic>.from(j['apk'] ?? {});
    final sums = Map<String, dynamic>.from(j['sha256'] ?? {});
    var abi = 'universel';
    if (supported) {
      final android = await DeviceInfoPlugin().androidInfo;
      abi = android.supportedAbis.firstWhere((a) => apks.containsKey(a), orElse: () => 'universel');
    }
    final url = apks[abi] ?? apks['universel'];
    if (url == null) return null;
    return AppUpdate(
      (j['version'] ?? '').toString(),
      build,
      (j['notes'] ?? '').toString(),
      j['obligatoire'] == true,
      url.toString(),
      sums[abi]?.toString(),
    );
  }

  /// Vérification silencieuse au démarrage (une fois par lancement).
  Future<void> checkOnStartup(BuildContext context) async {
    if (!supported || _checkedThisSession) return;
    _checkedThisSession = true;
    try {
      final u = await check();
      if (u != null && context.mounted) await showUpdateDialog(context, u);
    } catch (_) {
      // Pas de réseau : on réessaiera au prochain lancement.
    }
  }

  /// Vérification demandée depuis les Réglages.
  Future<void> checkManually(BuildContext context) async {
    if (!supported) {
      _snack(context, 'Les mises à jour automatiques concernent la version Android.');
      return;
    }
    try {
      final u = await check();
      if (!context.mounted) return;
      if (u == null) {
        _snack(context, 'ETIKPRO est à jour (version $currentVersion).');
      } else {
        await showUpdateDialog(context, u);
      }
    } catch (e) {
      if (context.mounted) _snack(context, 'Vérification impossible : $e');
    }
  }

  void _snack(BuildContext context, String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> showUpdateDialog(BuildContext context, AppUpdate u) => showDialog(
        context: context,
        barrierDismissible: !u.mandatory,
        builder: (_) => _UpdateDialog(update: u, current: currentVersion),
      );
}

class _UpdateDialog extends StatefulWidget {
  final AppUpdate update;
  final String current;
  const _UpdateDialog({required this.update, required this.current});
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  StreamSubscription<OtaEvent>? _sub;
  double? _progress;
  String? _status;
  bool _busy = false;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _start() {
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Téléchargement…';
    });
    try {
      _sub = OtaUpdate()
          .execute(
            widget.update.url,
            destinationFilename: 'ETIKPRO-${widget.update.version}.apk',
            sha256checksum: widget.update.sha256,
          )
          .listen((e) {
        if (!mounted) return;
        setState(() {
          switch (e.status) {
            case OtaStatus.DOWNLOADING:
              _progress = (double.tryParse(e.value ?? '') ?? 0) / 100;
              _status = 'Téléchargement… ${e.value ?? 0} %';
            case OtaStatus.INSTALLING:
            case OtaStatus.INSTALLATION_DONE:
              _progress = 1;
              _status = "Confirmez l'installation dans la fenêtre Android.";
              _busy = false;
            case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
              _busy = false;
              _status = "Autorisez ETIKPRO à installer des applications (Android vous le propose), puis réessayez.";
            case OtaStatus.CHECKSUM_ERROR:
              _busy = false;
              _status = 'Fichier corrompu, réessayez.';
            default:
              _busy = false;
              _status = 'Échec : ${e.value ?? e.status.name}';
          }
        });
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _status = 'Échec : $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.update;
    return PopScope(
      canPop: !u.mandatory && !_busy,
      child: AlertDialog(
        icon: const Icon(Icons.system_update, size: 36),
        title: Text('Nouvelle version ${u.version}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Version installée : ${widget.current}', style: const TextStyle(fontSize: 12)),
          if (u.notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(u.notes),
          ],
          if (_progress != null) ...[
            const SizedBox(height: 14),
            LinearProgressIndicator(value: _progress),
          ],
          if (_status != null) ...[
            const SizedBox(height: 8),
            Text(_status!, style: const TextStyle(fontSize: 13)),
          ],
          const SizedBox(height: 8),
          const Text('Vos données et votre licence sont conservées.', style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          if (!u.mandatory && !_busy)
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Plus tard')),
          FilledButton.icon(
            onPressed: _busy ? null : _start,
            icon: const Icon(Icons.download),
            label: Text(_status == null ? 'Mettre à jour' : 'Réessayer'),
          ),
        ],
      ),
    );
  }
}
