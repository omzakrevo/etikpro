import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/image_tools.dart';
import '../core/pdf_fonts.dart';
import '../core/templates.dart';
import '../core/utils.dart';
import 'label_pdf.dart';

/// Les 10 modèles graphiques d'étiquettes (avec logo).
///
/// Chaque modèle est dessiné sur une grille de référence de 60 × 40 mm puis
/// étiré à la taille réelle de l'étiquette (positions proportionnelles,
/// texte à l'échelle du plus petit côté et réduit s'il déborde).
/// Sur les toutes petites étiquettes, on revient à la mise en page standard
/// qui sait retirer les infos secondaires.
const labelLayouts = <String, String>{
  'standard': 'Standard (automatique)',
  'classique_logo': 'Classique logo',
  'centre': 'Centré',
  'bandeau': 'Bandeau noir',
  'grand_produit': 'Grand produit',
  'colonne': 'Colonne logo',
  'grille': 'Grille',
  'pastille': 'Pastille péremption',
  'medaillon': 'Médaillon élégant',
  'filigrane': 'Filigrane logo',
  'ticket': 'Style ticket',
};

const _mois = ['JANV.', 'FÉVR.', 'MARS', 'AVR.', 'MAI', 'JUIN', 'JUIL.', 'AOÛT', 'SEPT.', 'OCT.', 'NOV.', 'DÉC.'];

final _watermarkCache = <int, Uint8List>{};

/// Retourne null si le style n'utilise pas de modèle graphique, ou si
/// l'étiquette est trop petite pour lui.
pw.Widget? buildDesignedLabel(LabelData d, LabelStyle s, double wMm, double hMm, TextMeasure m) {
  if (s.layout == 'standard' || !labelLayouts.containsKey(s.layout)) return null;
  final u = (wMm / 60) < (hMm / 40) ? wMm / 60 : hMm / 40;
  if (u < 0.62) return null; // < ~37 × 25 mm : mise en page standard
  final c = _C(d, s, wMm, hMm, m);
  switch (s.layout) {
    case 'classique_logo':
      c.classique();
    case 'centre':
      c.centre();
    case 'bandeau':
      c.bandeau();
    case 'grand_produit':
      c.grandProduit();
    case 'colonne':
      c.colonne();
    case 'grille':
      c.grille();
    case 'pastille':
      c.pastille();
    case 'medaillon':
      c.medaillon();
    case 'filigrane':
      c.filigrane();
    case 'ticket':
      c.ticket();
  }
  return pw.SizedBox(
    width: c.w,
    height: c.h,
    child: pw.Stack(overflow: pw.Overflow.clip, children: c.items),
  );
}

class _C {
  final LabelData d;
  final LabelStyle s;
  final TextMeasure m;
  final double w, h, sx, sy, u;
  final items = <pw.Widget>[];

  _C(this.d, this.s, double wMm, double hMm, this.m)
      : w = wMm * PdfPageFormat.mm,
        h = hMm * PdfPageFormat.mm,
        sx = wMm * PdfPageFormat.mm / 60,
        sy = hMm * PdfPageFormat.mm / 40,
        u = ((wMm / 60) < (hMm / 40) ? wMm / 60 : hMm / 40) * PdfPageFormat.mm;

  static const black = PdfColors.black;
  static const white = PdfColors.white;

  double X(double x) => x * sx;
  double Y(double y) => y * sy;

  // ---------- Données ----------
  bool get phone => s.showPhone && d.phone.isNotEmpty;
  bool get product => s.showProduct && d.product.isNotEmpty;
  bool get temp => d.storageTemp.isNotEmpty;
  bool get dur => d.durationText.isNotEmpty;
  bool get hasLogo => d.logo != null && d.logo!.isNotEmpty;
  String get company => d.company.toUpperCase();
  String get prodDate => fmtDate(d.productionDate);
  String get expDate => fmtDate(d.expiryDate);

  String _short(String l) {
    final t = l.replaceFirst(RegExp(r"^date\s+(d'|d’|de\s+|du\s+)", caseSensitive: false), '').trim();
    return t.isEmpty ? l : t[0].toUpperCase() + t.substring(1);
  }

  String get prodLabel => _short(d.dateLabel);
  String get expLabel =>
      s.expiryLabel.toLowerCase().contains('péremption') ? 'Péremption' : _short(s.expiryLabel);
  String get bestBefore => s.expiryLabel.toLowerCase().contains('péremption') ||
          s.expiryLabel.toLowerCase().contains('consommer')
      ? 'À CONSOMMER AVANT LE'
      : s.expiryLabel.toUpperCase();
  String get weight => s.showWeight ? d.weight : '';
  String get lot => s.showLot ? d.lot : '';
  String get price => s.showPrice ? d.price : '';

  String meta({bool withDur = false, bool withLotWord = true}) => [
        if (lot.isNotEmpty) withLotWord ? 'Lot $lot' : lot,
        if (weight.isNotEmpty) weight,
        if (price.isNotEmpty) price,
        if (withDur && dur) d.durationText,
      ].join('  •  ');

  String get initials {
    final words = d.company.trim().split(RegExp(r'\s+')).where((e) => e.length > 2 || e == e.toUpperCase()).toList();
    final ws = words.isEmpty ? d.company.trim().split(RegExp(r'\s+')) : words;
    final l = ws.where((e) => e.isNotEmpty).map((e) => e[0].toUpperCase()).take(2).join();
    return l.isEmpty ? 'E' : l;
  }

  // ---------- Primitives ----------
  pw.TextStyle st(double size, {bool bold = false, bool italic = false, PdfColor color = black}) => pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        fontStyle: italic ? pw.FontStyle.italic : pw.FontStyle.normal,
        color: color,
        lineSpacing: 0,
      );

  /// Taille réelle (pt) d'un texte de taille [mm] (grille 60×40), réduite pour tenir dans [maxw] mm.
  double fit(String t, double mm, {bool bold = false, double? maxw}) {
    var size = mm * u;
    if (maxw != null) {
      final em = m.width(t, isBold: bold);
      final avail = X(maxw);
      if (em * size > avail && em > 0) size = avail / em;
    }
    return size;
  }

  /// anchor : 'l' gauche, 'c' centre, 'r' droite.
  void text(double x, double y, String t, double mm,
      {bool bold = false, bool italic = false, String anchor = 'l', double? maxw, PdfColor color = black}) {
    if (t.isEmpty) return;
    final size = fit(t, mm, bold: bold, maxw: maxw);
    final tw = m.width(t, isBold: bold) * size;
    final left = switch (anchor) { 'c' => X(x) - tw / 2, 'r' => X(x) - tw, _ => X(x) };
    items.add(pw.Positioned(
      left: left,
      top: Y(y),
      child: pw.SizedBox(
        width: tw + 2,
        child: pw.Text(t, maxLines: 1, softWrap: false, style: st(size, bold: bold, italic: italic, color: color)),
      ),
    ));
  }

  /// « Clé : valeur » avec la valeur en gras.
  void kv(double x, double y, String k, String v, double mm,
      {double? maxw, String anchor = 'l', PdfColor color = black, bool boldValue = true}) {
    final k1 = '$k : ';
    var size = mm * u;
    final em = m.width(k1) * 0.92 + m.width(v, isBold: boldValue);
    if (maxw != null && em * size > X(maxw)) size = X(maxw) / em;
    final tw = em * size;
    final left = switch (anchor) { 'c' => X(x) - tw / 2, 'r' => X(x) - tw, _ => X(x) };
    items.add(pw.Positioned(
      left: left,
      top: Y(y),
      child: pw.SizedBox(
        width: tw + 2,
        child: pw.RichText(
          maxLines: 1,
          softWrap: false,
          text: pw.TextSpan(children: [
            pw.TextSpan(text: k1, style: st(size * 0.92, color: color)),
            pw.TextSpan(text: v, style: st(size, bold: boldValue, color: color)),
          ]),
        ),
      ),
    ));
  }

  void box(double x0, double y0, double x1, double y1,
      {PdfColor? fill, double border = 0, double r = 0, PdfColor borderColor = black}) {
    items.add(pw.Positioned(
      left: X(x0),
      top: Y(y0),
      child: pw.Container(
        width: X(x1) - X(x0),
        height: Y(y1) - Y(y0),
        decoration: pw.BoxDecoration(
          color: fill,
          border: border > 0 ? pw.Border.all(color: borderColor, width: border * u) : null,
          borderRadius: r > 0 ? pw.BorderRadius.circular(r * u) : null,
        ),
      ),
    ));
  }

  void circle(double cx, double cy, double dia, {PdfColor fill = white}) {
    final dd = dia * u;
    items.add(pw.Positioned(
      left: X(cx) - dd / 2,
      top: Y(cy) - dd / 2,
      child: pw.Container(width: dd, height: dd, decoration: pw.BoxDecoration(color: fill, shape: pw.BoxShape.circle)),
    ));
  }

  /// Trait horizontal ; [dot] : pointillés ronds, [dash] : tirets.
  void hline(double x0, double x1, double y, {double width = 0.25, bool dash = false, bool dot = false}) {
    final lw = width * u;
    items.add(pw.Positioned(
      left: X(x0),
      top: Y(y) - lw,
      child: pw.CustomPaint(
        size: PdfPoint(X(x1) - X(x0), lw * 2),
        painter: (canvas, size) {
          canvas
            ..setStrokeColor(black)
            ..setLineWidth(lw);
          if (dot) {
            canvas
              ..setLineCap(PdfLineCap.round)
              ..setLineDashPattern([0, 0.9 * u]);
          } else if (dash) {
            canvas.setLineDashPattern([0.9 * u, 0.9 * u]);
          }
          canvas
            ..moveTo(0, size.y / 2)
            ..lineTo(size.x, size.y / 2)
            ..strokePath();
        },
      ),
    ));
  }

  void diamond(double cx, double cy, double r) {
    final rr = r * u;
    items.add(pw.Positioned(
      left: X(cx) - rr,
      top: Y(cy) - rr,
      child: pw.CustomPaint(
        size: PdfPoint(2 * rr, 2 * rr),
        painter: (canvas, size) {
          canvas
            ..setFillColor(black)
            ..moveTo(rr, 0)
            ..lineTo(2 * rr, rr)
            ..lineTo(rr, 2 * rr)
            ..lineTo(0, rr)
            ..closePath()
            ..fillPath();
        },
      ),
    ));
  }

  /// Logo de l'entreprise centré en (cx, cy), diamètre [dia] (mm grille).
  /// [onBlack] : posé sur un fond noir, on le met dans une pastille blanche.
  /// Sans logo : monogramme rond avec les initiales.
  void logo(double cx, double cy, double dia, {bool onBlack = false}) {
    if (hasLogo) {
      if (onBlack) circle(cx, cy, dia);
      final side = (onBlack ? dia * 0.7 : dia) * u;
      items.add(pw.Positioned(
        left: X(cx) - side / 2,
        top: Y(cy) - side / 2,
        child: pw.SizedBox(
          width: side,
          height: side,
          child: pw.Image(pw.MemoryImage(d.logo!), fit: pw.BoxFit.contain),
        ),
      ));
      return;
    }
    final fg = onBlack ? white : black, bg = onBlack ? black : white;
    circle(cx, cy, dia, fill: fg);
    final ring = dia * 0.86 * u;
    items.add(pw.Positioned(
      left: X(cx) - ring / 2,
      top: Y(cy) - ring / 2,
      child: pw.Container(
        width: ring,
        height: ring,
        decoration: pw.BoxDecoration(shape: pw.BoxShape.circle, border: pw.Border.all(color: bg, width: dia * 0.035 * u)),
      ),
    ));
    final size = fit(initials, dia * 0.42, bold: true, maxw: dia * 0.7 * u / sx);
    final tw = m.width(initials, isBold: true) * size;
    items.add(pw.Positioned(
      left: X(cx) - tw / 2,
      top: Y(cy) - size * 0.55,
      child: pw.SizedBox(width: tw + 2, child: pw.Text(initials, style: st(size, bold: true, color: bg))),
    ));
  }

  void qr(double x, double y, double size) {
    final sz = size * u;
    items.add(pw.Positioned(
      left: X(x),
      top: Y(y),
      child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: d.qrText, width: sz, height: sz, drawText: false),
    ));
  }

  void frame({double r = 1.6, double width = 0.35}) => box(0.4, 0.4, 59.6, 39.6, border: width, r: r);

  // ---------- Les 10 modèles ----------

  void classique() {
    frame();
    logo(8, 8.2, 12);
    final qrOn = s.showQr;
    final mw = qrOn ? 41.0 : 56.0;
    if (s.companyBand) {
      final size = fit(company, 3.2, bold: true, maxw: (qrOn ? 27.5 : 42) - 1.8);
      final bw = m.width(company, isBold: true) * size / sx + 1.8;
      box(15.5, 2, 15.5 + bw, 6.6, fill: black);
      text(16.4, 2.55, company, 3.2, bold: true, maxw: bw - 1.8, color: white);
    } else {
      text(15.6, 2.3, company, 3.4, bold: true, maxw: 42);
    }
    if (phone) text(15.6, 7.6, 'Tél : ${d.phone}', 2.5, maxw: 42);
    var y = 15.6;
    if (product) {
      text(1.8, y, d.product, 5, bold: true, maxw: mw);
      y += 6.8;
    } else {
      y += 2;
    }
    kv(1.8, y, prodLabel, prodDate, 2.9, maxw: mw);
    kv(1.8, y + 4, expLabel, expDate, 3.3, maxw: mw);
    var yy = y + 8.4;
    if (temp) {
      kv(1.8, yy, s.tempLabel, d.storageTemp, 2.9, maxw: mw);
      yy += 4;
    }
    final mt = meta(withDur: true);
    if (mt.isNotEmpty && yy < 36) text(1.8, yy, mt, 2.6, bold: true, maxw: mw);
    if (qrOn) {
      qr(44.5, 14, 14);
      text(51.5, 29.5, 'Scannez-moi', 1.9, anchor: 'c');
    }
  }

  void centre() {
    frame();
    logo(30, 7.2, 11);
    text(30, 13.6, company, 3.3, bold: true, anchor: 'c', maxw: 54);
    if (phone) text(30, 17.4, 'Tél : ${d.phone}', 2.3, anchor: 'c', maxw: 54);
    if (product) {
      final size = fit(d.product, 5.6, bold: true, maxw: 46);
      final pw_ = m.width(d.product, isBold: true) * size / sx;
      text(30, 20.6, d.product, 5.6, bold: true, anchor: 'c', maxw: 46);
      hline(3, 30 - pw_ / 2 - 2, 24.0);
      hline(30 + pw_ / 2 + 2, 57, 24.0);
    }
    box(2.2, 28.2, 29.2, 35.6, border: 0.3, r: 1);
    text(15.7, 28.8, prodLabel.toUpperCase(), 1.9, anchor: 'c', maxw: 25);
    text(15.7, 31.3, prodDate, 3.4, bold: true, anchor: 'c', maxw: 25);
    box(30.8, 28.2, 57.8, 35.6, fill: black, r: 1);
    text(44.3, 28.8, expLabel.toUpperCase(), 1.9, anchor: 'c', maxw: 25, color: white);
    text(44.3, 31.3, expDate, 3.4, bold: true, anchor: 'c', maxw: 25, color: white);
    final bottom = [if (temp) 'Conserver à ${d.storageTemp}', if (meta().isNotEmpty) meta()].join('  •  ');
    text(30, 36.4, bottom, 2.2, anchor: 'c', maxw: 55);
  }

  void bandeau() {
    frame();
    box(0.4, 0.4, 59.6, 12.5, fill: black, r: 1.6);
    box(0.4, 6, 59.6, 12.5, fill: black);
    logo(7.2, 6.5, 9.6, onBlack: true);
    text(13.6, phone ? 2.4 : 4.4, company, 3.6, bold: true, maxw: 44.5, color: white);
    if (phone) text(13.6, 7.3, 'Tél : ${d.phone}', 2.5, maxw: 44.5, color: white);
    if (product) text(30, 14.4, d.product, 6, bold: true, anchor: 'c', maxw: 55);
    hline(2, 58, 22.3, width: 0.2);
    final mw = s.showQr ? 41.0 : 56.0;
    kv(2, 23.8, prodLabel, prodDate, 2.8, maxw: mw);
    kv(2, 27.6, expLabel, expDate, 3.3, maxw: mw);
    var y = 31.9;
    if (temp) {
      kv(2, y, s.tempLabel, d.storageTemp, 2.8, maxw: mw);
      y += 3.7;
    }
    final mt = meta(withDur: !temp);
    if (mt.isNotEmpty && y < 36) text(2, y, mt, 2.5, bold: true, maxw: mw);
    if (s.showQr) qr(45, 24.2, 13);
  }

  void grandProduit() {
    frame();
    logo(5.6, 5.4, 8);
    text(10.8, phone ? 2.2 : 3.6, company, 2.9, bold: true, maxw: 47.5);
    if (phone) text(10.8, 5.9, 'Tél : ${d.phone}', 2.2, maxw: 47.5);
    hline(2, 58, 10.6, width: 0.2);
    final words = d.product.trim().split(RegExp(r'\s+'));
    final first = (product && words.isNotEmpty) ? words.first.toUpperCase() : company;
    final rest = product && words.length > 1 ? words.sublist(1).join(' ').toUpperCase() : '';
    text(30, 12.6, first, 8.4, bold: true, anchor: 'c', maxw: 55);
    final second = [if (rest.isNotEmpty) rest, if (weight.isNotEmpty) weight].join('  ·  ');
    text(30, 21.4, second, 3.4, anchor: 'c', maxw: 55);
    final info = [
      '$prodLabel : $prodDate',
      if (temp) 'Conserver à ${d.storageTemp}',
      if (lot.isNotEmpty) 'Lot $lot',
    ].join('  •  ');
    text(30, 26.4, info, 2.3, anchor: 'c', maxw: 55);
    box(0.4, 30.4, 59.6, 39.6, fill: black, r: 1.6);
    box(0.4, 30.4, 59.6, 34, fill: black);
    text(30, 32.2, '$bestBefore  $expDate', 3.4, bold: true, anchor: 'c', maxw: 55, color: white);
  }

  void colonne() {
    frame();
    box(0.4, 0.4, 18, 39.6, fill: black, r: 1.6);
    box(10, 0.4, 18, 39.6, fill: black);
    logo(9.2, 9.6, 13, onBlack: true);
    final words = company.split(RegExp(r'\s+'));
    var l1 = company, l2 = '';
    if (words.length > 1) {
      var best = 1 << 30;
      for (var i = 1; i < words.length; i++) {
        final a = words.sublist(0, i).join(' '), b = words.sublist(i).join(' ');
        final diff = (a.length - b.length).abs();
        if (diff < best) {
          best = diff;
          l1 = a;
          l2 = b;
        }
      }
    }
    text(9.2, 18.4, l1, 2.8, bold: true, anchor: 'c', maxw: 16, color: white);
    if (l2.isNotEmpty) text(9.2, 21.6, l2, 2.8, bold: true, anchor: 'c', maxw: 16, color: white);
    if (phone) {
      box(4, 26.1, 14.4, 26.3, fill: white);
      text(9.2, 28, 'Tél', 2, anchor: 'c', color: white);
      final p = d.phone.replaceFirst(RegExp(r'^\+226\s*'), '');
      text(9.2, 30.8, p, 2.4, bold: true, anchor: 'c', maxw: 16, color: white);
    }
    const x = 20.5, mw = 37.8;
    if (product) text(x, 2.2, d.product, 5.4, bold: true, maxw: mw);
    final mt = meta();
    if (mt.isNotEmpty) text(x, 9.4, mt, 2.5, bold: true, maxw: mw);
    hline(x, 58, 13.4, width: 0.2);
    kv(x, 15.4, prodLabel, prodDate, 2.9, maxw: mw);
    box(x - 0.6, 19.6, 58.4, 25.8, border: 0.35, r: 0.8);
    kv(x + 0.6, 20.9, expLabel, expDate, 3.3, maxw: mw - 1.5);
    var y = 28.2;
    if (temp) {
      kv(x, y, s.tempLabel == 'Conservation' ? 'Conservation' : s.tempLabel, d.storageTemp, 2.9, maxw: mw);
      y += 4.2;
    }
    if (dur) kv(x, y, 'Durée', d.durationText, 2.9, maxw: mw);
  }

  void grille() {
    frame();
    logo(6, 6, 8.6);
    text(11.6, phone ? 1.9 : 3.6, company, 3.1, bold: true, maxw: 46.5);
    if (phone) text(11.6, 5.9, 'Tél : ${d.phone}', 2.3, maxw: 46.5);
    hline(1.6, 58.4, 10.8, width: 0.3);
    text(30, 11.8, (product ? d.product : company).toUpperCase(), 4.6, bold: true, anchor: 'c', maxw: 55);
    final cells = <(String, String, bool)>[
      (prodLabel.toUpperCase(), prodDate, false),
      (expLabel.toUpperCase(), expDate, true),
      if (temp) ('CONSERVATION', d.storageTemp, false),
      if (weight.isNotEmpty || lot.isNotEmpty)
        (
          [if (weight.isNotEmpty) 'POIDS', if (lot.isNotEmpty) 'LOT'].join(' / '),
          [if (weight.isNotEmpty) weight, if (lot.isNotEmpty) lot].join(' · '),
          false
        ),
      if (dur) ('DURÉE', d.durationText, false),
      if (price.isNotEmpty) ('PRIX', price, false),
    ].take(4).toList();
    const x0 = 1.6, y0 = 18.4, cw = 28.4;
    final rows = cells.length > 2 ? 2 : 1;
    final ch = rows == 2 ? 9.8 : 19.6;
    for (var i = 0; i < cells.length; i++) {
      final (k, v, inv) = cells[i];
      final cx = x0 + (i % 2) * cw, cy = y0 + (i ~/ 2) * ch;
      if (inv) {
        box(cx + 0.3, cy + 0.3, cx + cw - 0.3, cy + ch - 0.3, fill: black, r: 0.6);
      } else {
        box(cx + 0.3, cy + 0.3, cx + cw - 0.3, cy + ch - 0.3, border: 0.25, r: 0.6);
      }
      final col = inv ? white : black;
      final top = cy + (ch - 7.6) / 2;
      text(cx + cw / 2, top + 1.0, k, 1.9, anchor: 'c', maxw: cw - 2, color: col);
      text(cx + cw / 2, top + 3.8, v, 3.5, bold: true, anchor: 'c', maxw: cw - 2, color: col);
    }
  }

  void pastille() {
    frame();
    logo(6.2, 6.6, 9.6);
    final words = company.split(RegExp(r'\s+'));
    final half = (words.length / 2).ceil();
    final l1 = words.take(half).join(' '), l2 = words.skip(half).join(' ');
    text(12.4, l2.isEmpty ? 4.4 : 2.6, l1, 3, bold: true, maxw: 25.5);
    if (l2.isNotEmpty) text(12.4, 6.2, l2, 3, bold: true, maxw: 25.5);
    if (phone) text(2, 12.6, 'Tél : ${d.phone}', 2.3, maxw: 36);
    if (product) text(2, 16.4, d.product, 4.8, bold: true, maxw: 36);
    var y = 23.6;
    kv(2, y, prodLabel, prodDate, 2.7, maxw: 36);
    y += 3.8;
    if (temp) {
      kv(2, y, s.tempLabel, d.storageTemp, 2.7, maxw: 36);
      y += 4;
    }
    final mt = meta();
    if (mt.isNotEmpty) {
      text(2, y, mt, 2.5, bold: true, maxw: 36);
      y += 3.8;
    }
    if (dur && y < 36.5) text(2, y, 'Durée : ${d.durationText}', 2.3, maxw: 36);
    box(39.6, 2.2, 57.8, 37.8, fill: black, r: 2);
    final head = bestBefore;
    if (head == 'À CONSOMMER AVANT LE') {
      text(48.7, 4.2, 'À CONSOMMER', 1.9, bold: true, anchor: 'c', maxw: 17, color: white);
      text(48.7, 6.6, 'AVANT LE', 1.9, bold: true, anchor: 'c', maxw: 17, color: white);
    } else {
      text(48.7, 5.2, head, 1.9, bold: true, anchor: 'c', maxw: 17, color: white);
    }
    final e = d.expiryDate;
    text(48.7, 10.4, e.day.toString().padLeft(2, '0'), 11, bold: true, anchor: 'c', maxw: 17, color: white);
    text(48.7, 23.4, _mois[e.month - 1], 4, bold: true, anchor: 'c', maxw: 17, color: white);
    text(48.7, 28.6, '${e.year}', 4, anchor: 'c', maxw: 17, color: white);
  }

  void medaillon() {
    box(0.6, 4.2, 59.4, 39.4, border: 0.4, r: 3);
    box(1.6, 5.2, 58.4, 38.4, border: 0.15, r: 2.4);
    circle(30, 5.4, 12.4);
    logo(30, 5.4, 9.8);
    text(30, 11.4, company, 3.1, bold: true, anchor: 'c', maxw: 50);
    if (phone) text(30, 15.0, '— ${d.phone} —', 2.1, anchor: 'c', maxw: 50);
    if (product) text(30, 18.4, d.product, 5.6, bold: true, anchor: 'c', maxw: 50);
    hline(8, 26.6, 26.2, width: 0.15);
    hline(33.4, 52, 26.2, width: 0.15);
    diamond(30, 26.2, 1);
    final info = ['$prodLabel : $prodDate', if (temp) 'Conserver à ${d.storageTemp}'].join('  ·  ');
    text(30, 28.2, info, 2.3, anchor: 'c', maxw: 52);
    kv(30, 32, expLabel, expDate, 3.3, anchor: 'c', maxw: 52);
  }

  void filigrane() {
    frame();
    if (hasLogo) {
      final wm = _watermarkCache[d.logo!.hashCode ^ d.logo!.length] ??= dottedWatermark(d.logo!);
      final side = 34 * u;
      items.add(pw.Positioned(
        left: X(30) - side / 2,
        top: Y(20) - side / 2,
        child: pw.SizedBox(width: side, height: side, child: pw.Image(pw.MemoryImage(wm), fit: pw.BoxFit.contain)),
      ));
    }
    // Trame légère : le texte reste lisible par-dessus
    void t(double y, String v, double mm, {bool bold = false}) {
      final size = fit(v, mm, bold: bold, maxw: 54);
      final tw = m.width(v, isBold: bold) * size;
      items.add(pw.Positioned(
        left: X(30) - tw / 2 - 1,
        top: Y(y) - 0.4,
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 1),
          child: pw.SizedBox(width: tw + 2, child: pw.Text(v, maxLines: 1, softWrap: false, style: st(size, bold: bold))),
        ),
      ));
    }

    t(2.0, company, 3.2, bold: true);
    if (phone) t(6.0, 'Tél : ${d.phone}', 2.3);
    if (product) t(12.4, d.product, 6.2, bold: true);
    t(22.4, '$prodLabel : $prodDate', 2.8);
    t(26.4, '${expLabel.toUpperCase()} : $expDate', 3.4, bold: true);
    if (temp) t(31.2, '${s.tempLabel} : ${d.storageTemp}', 2.8);
    final mt = meta(withDur: true);
    if (mt.isNotEmpty) t(35.0, mt, 2.4);
  }

  void ticket() {
    frame();
    logo(4.8, 4.6, 6.6);
    final hasSub = d.extra.isNotEmpty;
    final phoneW = phone ? m.width(d.phone, isBold: true) * fit(d.phone, 2.2) / sx + 2 : 0.0;
    text(9.2, hasSub ? 1.9 : 3.2, company, 3, bold: true, maxw: 58 - 9.2 - phoneW);
    if (phone) text(58, 2.3, d.phone, 2.2, bold: true, anchor: 'r');
    if (hasSub) text(9.2, 5.4, d.extra, 1.9, italic: true, maxw: 48);
    hline(1.6, 58.4, 9.0, width: 0.2, dash: true);
    final wgt = weight.isNotEmpty ? weight : price;
    final wW = wgt.isEmpty ? 0.0 : m.width(wgt, isBold: true) * fit(wgt, 3.6, bold: true) / sx + 2;
    if (product) text(1.8, 10.2, d.product, 4.6, bold: true, maxw: 56 - wW);
    if (wgt.isNotEmpty) text(58.2, 10.9, wgt, 3.6, bold: true, anchor: 'r');
    hline(1.6, 58.4, 16.6, width: 0.2, dash: true);
    final rows = <(String, String, bool)>[
      (prodLabel, prodDate, false),
      (expLabel, expDate, true),
      if (temp) ('Conservation', d.storageTemp, false),
      if (dur) ('Durée', d.durationText, false),
      if (lot.isNotEmpty) ('Lot', lot, false),
    ];
    final right = s.showQr ? 42.2 : 58.2;
    final step = rows.length <= 4 ? 4.4 : 3.8;
    var y = 18.2;
    for (final (k, v, strong) in rows) {
      final mm = strong ? 3.1 : 2.7;
      final kSize = fit(k, mm * 0.92);
      final kW = m.width(k) * kSize / sx;
      final vSize = fit(v, mm, bold: strong);
      final vW = m.width(v, isBold: strong) * vSize / sx;
      text(1.8, y, k, mm * 0.92);
      text(right, y, v, mm, bold: strong, anchor: 'r');
      final x0 = 1.8 + kW + 0.8, x1 = right - vW - 0.8;
      if (x1 > x0 + 1) hline(x0, x1, y + mm * 0.8, width: 0.3, dot: true);
      y += step;
    }
    if (s.showQr) {
      qr(44.6, 18.6, 13.6);
      text(51.4, 33.6, 'Traçabilité', 1.9, anchor: 'c');
    }
  }
}

