import 'dart:io';
import 'dart:typed_data';

import 'package:etikpro/core/models.dart';
import 'package:etikpro/core/templates.dart';
import 'package:etikpro/label/label_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => initializeDateFormatting('fr_FR'));

  test('Les 10 modèles graphiques se dessinent sur tous les formats', () async {
    final outDir = Platform.environment['LABEL_OUT'];
    final logoPath = Platform.environment['LABEL_LOGO'];
    final logo = logoPath != null ? File(logoPath).readAsBytesSync() : null;
    for (final withLogo in [true, false]) {
      final data = LabelData(
        company: 'Volaille du Faso',
        phone: '+226 70 12 34 56',
        product: 'Poulet entier',
        dateLabel: "Date d'abattage",
        productionDate: DateTime(2026, 12, 14),
        expiryDate: DateTime(2026, 12, 19),
        storageTemp: '0 à 4 °C',
        durationText: '5 jours',
        weight: '1,2 kg',
        lot: 'L2612',
        logo: withLogo ? (logo == null ? null : Uint8List.fromList(logo)) : null,
      );
      for (final st in builtinLabelStyles.where((e) => e.layout != 'standard')) {
        for (final f in builtinLabelFormats.where((f) => f.mode != PrintMode.a4)) {
          final pdf = await buildLabelsPdf(data: data, style: st, format: f, copies: 1);
          expect(pdf.length, greaterThan(500));
          if (outDir != null && (f.id == 'tspl_60x40' || f.id == 'tspl_50x30' || f.id == 'pos_80' || f.id == 'tspl_50x25')) {
            File('$outDir/${st.id}_${f.id}_${withLogo ? 'logo' : 'mono'}.pdf').writeAsBytesSync(pdf);
          }
        }
      }
    }
  });
}
