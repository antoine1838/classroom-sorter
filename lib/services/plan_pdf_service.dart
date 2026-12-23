/// Génération et partage d'une version PDF non modifiable d'un plan.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../l10n/generated/app_localizations.dart';
import '../l10n/student_name.dart';
import '../models/classroom.dart';
import '../models/room.dart';
import '../models/student.dart';

typedef PdfSharer = Future<void> Function(Uint8List bytes, String filename);

/// Mesure de texte du PDF, pour une taille de 1 pt : largeur d'un texte et
/// hauteur d'une ligne. Injectable pour tester sans charger de police.
class PdfTextMeasure {
  const PdfTextMeasure({required this.widthAt1, required this.lineHeight});

  final double Function(String text) widthAt1;
  final double lineHeight;
}

/// Ce que toutes les cases d'une page partagent : palette, libellés et
/// dimensions d'une case. Regroupé pour ne pas passer huit paramètres à chaque
/// case.
class _SeatCellStyle {
  const _SeatCellStyle({
    required this.genderPalette,
    required this.l10n,
    required this.rowHeight,
    required this.cellWidth,
    required this.measure,
    required this.includeDetails,
  });

  final GenderColorPalette genderPalette;
  final AppLocalizations l10n;
  final double rowHeight;
  final double cellWidth;
  final PdfTextMeasure measure;
  final bool includeDetails;
}

class PlanPdfService {
  PlanPdfService({PdfSharer? sharePdf}) : _sharePdf = sharePdf ?? _share;

  final PdfSharer _sharePdf;

  static const _pageMargin = 24.0;

  /// Taille de base du nom de l'élève ; il grandit jusqu'à [_maxNameFontSize]
  /// quand la case a de la place.
  static const _nameFontSize = 8.0;
  static const _maxNameFontSize = 24.0;
  static const _nameSizeStep = 0.5;

  /// Plancher de réduction du nom : en dessous, il est coupé en plein mot
  /// plutôt que rendu illisible.
  static const _minNameFontSize = 4.0;
  static const _detailsFontSize = 4.5;

  /// Marges intérieures d'une case : à gauche, de quoi laisser voir le liseré
  /// de genre décalé par un dossier à l'est.
  static const _padLeft = 7.0;
  static const _padLeftBackrestEast = 11.0;
  static const _padRight = 4.0;
  static const _detailsPadTop = 12.0;
  static const _detailsPadBottom = 4.0;
  static const _nameDetailsGap = 2.0;
  static const _padVertical = 3.0;

  /// Hauteur maximale d'une case : quatre rangs remplissent la page, et les
  /// salles de un à trois rangs ne donnent pas des cases démesurées.
  static const _maxRowHeight = 120.0;

  /// En dessous, la case n'a plus la place d'afficher les attributs de
  /// l'élève : on garde seulement son nom, lisible.
  static const _detailsMinRowHeight = 42.0;

  /// Largeur d'un couloir, entre deux colonnes comme entre deux rangs.
  static const aisleSize = 10.0;

  /// Marge qui absorbe l'arrondi des flottants : sans elle, le dernier rang
  /// dépasse la hauteur disponible de quelques epsilon et le tableau le
  /// supprime en silence.
  static const _layoutSlack = 1.0;

  /// Hauteur de chaque rang pour que [rows] rangs et [aisles] couloirs
  /// tiennent dans [availableHeight] (plafonnée à [_maxRowHeight]).
  @visibleForTesting
  static double rowHeightFor(
    double? availableHeight,
    int rows, {
    int aisles = 0,
  }) {
    if (availableHeight == null || !availableHeight.isFinite || rows <= 0) {
      return _maxRowHeight;
    }
    return math.min(
      _maxRowHeight,
      (availableHeight - _layoutSlack - aisles * aisleSize) / rows,
    );
  }

  /// Largeur d'une colonne de la salle, couloirs déduits ; à défaut de mesure,
  /// celle d'une page A4 paysage entre ses marges.
  @visibleForTesting
  static double cellWidthFor(
    double? availableWidth,
    int cols, {
    int aisles = 0,
  }) {
    final width = availableWidth != null && availableWidth.isFinite
        ? availableWidth
        : PdfPageFormat.a4.landscape.width - 2 * _pageMargin;
    return (width - aisles * aisleSize) / math.max(1, cols);
  }

  /// Taille du nom : celle par défaut, réduite (jusqu'à [_minNameFontSize])
  /// pour que le plus long mot tienne sur une ligne de [width].
  @visibleForTesting
  static double nameFontSizeFor(
    String name,
    double width,
    PdfTextMeasure measure,
  ) {
    var longestWord = 0.0;
    for (final word in name.split(' ')) {
      longestWord = math.max(longestWord, measure.widthAt1(word));
    }
    if (longestWord <= 0) return _nameFontSize;
    // 3 % de marge : un mot exactement à la largeur serait coupé par l'arrondi.
    return math.min(
      _nameFontSize,
      math.max(_minNameFontSize, width * 0.97 / longestWord),
    );
  }

  /// Nombre de lignes de [text] à la taille [fontSize] dans [width], renvoyé
  /// à la ligne aux espaces comme `pw.Text` ; un mot plus large que [width]
  /// est coupé et occupe plusieurs lignes.
  @visibleForTesting
  static int lineCountFor(
    String text,
    double fontSize,
    double width,
    PdfTextMeasure measure,
  ) {
    final space = measure.widthAt1(' ') * fontSize;
    var lines = 0;
    for (final paragraph in text.split('\n')) {
      var used = 0.0;
      var paragraphLines = 1;
      for (final word in paragraph.split(' ')) {
        final wordWidth = measure.widthAt1(word) * fontSize;
        if (used > 0 && used + space + wordWidth > width) {
          paragraphLines++;
          used = 0;
        }
        if (wordWidth > width) {
          final extraLines = (wordWidth / width).ceil() - 1;
          paragraphLines += extraLines;
          used = wordWidth - extraLines * width;
        } else {
          used += (used > 0 ? space : 0) + wordWidth;
        }
      }
      lines += paragraphLines;
    }
    return lines;
  }

  /// Tailles du texte et présence des attributs pour une case de [cellWidth]
  /// sur [rowHeight]. Le nom passe toujours en premier : les attributs ne sont
  /// affichés que s'ils tiennent avec lui à la taille de base. Le tout grandit
  /// ensuite tant que la case le permet. [details] vide : le nom seul.
  @visibleForTesting
  static ({double nameSize, double detailsSize, bool showDetails})
  seatTextLayout({
    required String name,
    required String details,
    required double cellWidth,
    required double rowHeight,
    required double padLeft,
    required PdfTextMeasure measure,
  }) {
    final width = math.max(1.0, cellWidth - padLeft - _padRight);
    final baseSize = nameFontSizeFor(name, width, measure);

    double detailsSizeFor(double nameSize) =>
        _detailsFontSize * math.max(1.0, nameSize / _nameFontSize);

    double heightFor(String text, double size) =>
        lineCountFor(text, size, width, measure) * size * measure.lineHeight;

    bool fits(double nameSize, {required bool withDetails}) {
      final nameHeight = heightFor(name, nameSize);
      return withDetails
          ? nameHeight +
                    _nameDetailsGap +
                    heightFor(details, detailsSizeFor(nameSize)) <=
                rowHeight - _detailsPadTop - _detailsPadBottom
          : nameHeight <= rowHeight - 2 * _padVertical;
    }

    final showDetails =
        details.isNotEmpty &&
        rowHeight >= _detailsMinRowHeight &&
        fits(baseSize, withDetails: true);

    var nameSize = baseSize;
    // Un nom déjà réduit pour sa largeur ne peut pas grandir.
    if (baseSize == _nameFontSize) {
      for (
        var size = _nameFontSize + _nameSizeStep;
        size <= _maxNameFontSize;
        size += _nameSizeStep
      ) {
        // Agrandir ne doit jamais couper un mot en deux.
        if (!_wordsFit(name, size, width, measure) ||
            !fits(size, withDetails: showDetails) ||
            (showDetails &&
                !_wordsFit(details, detailsSizeFor(size), width, measure))) {
          break;
        }
        nameSize = size;
      }
    }
    return (
      nameSize: nameSize,
      detailsSize: detailsSizeFor(nameSize),
      showDetails: showDetails,
    );
  }

  static bool _wordsFit(
    String text,
    double fontSize,
    double width,
    PdfTextMeasure measure,
  ) => text
      .split(RegExp(r'[ \n]'))
      .every((word) => measure.widthAt1(word) * fontSize <= width * 0.97);

  /// Les libellés viennent de [l10n] : le PDF suit la langue de l'appelant.
  /// Sans [includeDetails], seuls les noms sont imprimés : ni attributs, ni
  /// liseré de genre.
  Future<Uint8List> build(
    ClassGroup classGroup, {
    required AppLocalizations l10n,
    GenderColorPalette genderPalette = GenderColorPalette.tealCorail,
    bool includeDetails = false,
  }) async {
    final document = pw.Document();
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
    );
    final room = classGroup.room;
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              classGroup.name,
              style: const pw.TextStyle(
                fontSize: 22,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Expanded(
              // La place restante dépend du titre et du pied de page : on la
              // lit à la mise en page pour répartir les rangs dessus.
              child: pw.LayoutBuilder(
                builder: (context, constraints) {
                  final rowHeight = rowHeightFor(
                    constraints?.maxHeight,
                    room.rows,
                    aisles: room.rowAisles.length,
                  );
                  final cellWidth = cellWidthFor(
                    constraints?.maxWidth,
                    room.cols,
                    aisles: room.colAisles.length,
                  );
                  final font = regular.getFont(context);
                  final style = _SeatCellStyle(
                    genderPalette: genderPalette,
                    includeDetails: includeDetails,
                    l10n: l10n,
                    rowHeight: rowHeight,
                    cellWidth: cellWidth,
                    measure: PdfTextMeasure(
                      widthAt1: (text) => font.stringMetrics(text).advanceWidth,
                      lineHeight: font.emptyLineHeight,
                    ),
                  );
                  return _seatTable(classGroup, style);
                },
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Text(l10n.pdfFrontOfRoom, textAlign: pw.TextAlign.center),
          ],
        ),
      ),
    );
    return document.save();
  }

  Future<void> export(
    ClassGroup classGroup, {
    required AppLocalizations l10n,
    GenderColorPalette genderPalette = GenderColorPalette.tealCorail,
    bool includeDetails = false,
  }) async {
    final bytes = await build(
      classGroup,
      l10n: l10n,
      genderPalette: genderPalette,
      includeDetails: includeDetails,
    );
    await _sharePdf(bytes, '${_safeFilename(classGroup.name)}.pdf');
  }

  static Future<void> _share(Uint8List bytes, String filename) =>
      Printing.sharePdf(bytes: bytes, filename: filename);

  /// La grille de la salle, avec une colonne ou un rang étroit et vide à
  /// l'emplacement de chaque couloir.
  pw.Widget _seatTable(ClassGroup classGroup, _SeatCellStyle style) {
    final room = classGroup.room;
    // null : un couloir de colonne.
    final columns = <int?>[
      for (var column = 0; column < room.cols; column++) ...[
        column,
        if (room.colAisles.contains(column)) null,
      ],
    ];
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey600),
      defaultColumnWidth: const pw.FlexColumnWidth(),
      columnWidths: {
        for (var i = 0; i < columns.length; i++)
          if (columns[i] == null) i: const pw.FixedColumnWidth(aisleSize),
      },
      children: [
        // Le devant de la salle (rang 0) est en bas de la page.
        for (var row = room.rows - 1; row >= 0; row--) ...[
          _seatRow(classGroup, row, columns, style),
          if (room.rowAisles.contains(row - 1)) _aisleRow(columns.length),
        ],
      ],
    );
  }

  pw.TableRow _seatRow(
    ClassGroup classGroup,
    int row,
    List<int?> columns,
    _SeatCellStyle style,
  ) => pw.TableRow(
    children: [
      for (final column in columns)
        column == null
            ? pw.SizedBox()
            : _seatCell(classGroup, row, column, style),
    ],
  );

  pw.TableRow _aisleRow(int length) => pw.TableRow(
    children: [for (var i = 0; i < length; i++) pw.SizedBox(height: aisleSize)],
  );

  pw.Widget _seatCell(
    ClassGroup classGroup,
    int row,
    int column,
    _SeatCellStyle style,
  ) {
    final l10n = style.l10n;
    final rowHeight = style.rowHeight;
    final room = classGroup.room;
    if (!room.isSeat(row, column)) {
      return pw.Container(color: PdfColors.grey300, height: rowHeight);
    }
    final student = classGroup.studentById(
      classGroup.assignment['$row,$column'],
    );
    if (student == null) {
      return pw.Container(
        height: rowHeight,
        alignment: pw.Alignment.center,
        child: pw.Text(
          l10n.pdfFreeSeat,
          style: const pw.TextStyle(fontSize: 8),
        ),
      );
    }

    final stripe = style.includeDetails
        ? _genderColor(student.gender, style.genderPalette)
        : null;
    final backrest = room.facingOf(row, column);
    // Comme dans la grille interactive, le dossier garde la priorité visuelle
    // sur le liseré. Lorsqu'il est à gauche, on décale ce dernier vers
    // l'intérieur de la carte plutôt que de masquer l'un des deux repères.
    final stripeLeft = backrest == Facing.est ? 6.0 : 2.0;
    final padLeft = backrest == Facing.est && stripe != null
        ? _padLeftBackrestEast
        : _padLeft;
    final details = style.includeDetails
        ? _attributeDetails(student, l10n)
        : '';
    final text = seatTextLayout(
      name: l10n.studentName(student),
      details: details,
      cellWidth: style.cellWidth,
      rowHeight: rowHeight,
      padLeft: padLeft,
      measure: style.measure,
    );
    final showDetails = text.showDetails;
    return pw.Container(
      height: rowHeight,
      child: pw.Stack(
        children: [
          pw.Positioned.fill(
            child: pw.Container(
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey700),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
              ),
              padding: pw.EdgeInsets.fromLTRB(
                padLeft,
                showDetails ? _detailsPadTop : _padVertical,
                _padRight,
                showDetails ? _detailsPadBottom : _padVertical,
              ),
              // Filet de sécurité : si le texte dépasse malgré tout la case, il
              // est réduit au lieu d'être supprimé en silence par la mise en
              // page.
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                child: pw.SizedBox(
                  width: math.max(1.0, style.cellWidth - padLeft - _padRight),
                  child: pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.Text(
                        l10n.studentName(student),
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(fontSize: text.nameSize),
                      ),
                      if (showDetails) ...[
                        pw.SizedBox(height: _nameDetailsGap),
                        pw.Text(
                          details,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(fontSize: text.detailsSize),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (stripe != null)
            pw.Positioned(
              top: 2,
              bottom: 2,
              left: stripeLeft,
              child: pw.Container(width: 3, color: stripe),
            ),
          _backrest(backrest),
        ],
      ),
    );
  }

  pw.Widget _backrest(Facing facing) {
    final horizontal = facing == Facing.nord || facing == Facing.sud;
    final top = switch (facing) {
      Facing.nord => 2.0,
      _ => null,
    };
    final bottom = switch (facing) {
      Facing.sud => 2.0,
      _ => null,
    };
    final left = switch (facing) {
      Facing.est => 0.0,
      Facing.nord || Facing.sud => 18.0,
      Facing.ouest => null,
    };
    final right = switch (facing) {
      Facing.ouest => 0.0,
      Facing.nord || Facing.sud => 18.0,
      Facing.est => null,
    };
    return pw.Positioned(
      top: horizontal ? top : 0,
      bottom: horizontal ? bottom : 0,
      left: left,
      right: right,
      child: pw.Container(
        width: horizontal ? 24 : 2,
        height: horizontal ? 2 : null,
        color: PdfColors.black,
      ),
    );
  }

  String _attributeDetails(Student student, AppLocalizations l10n) {
    final level = switch (student.level) {
      Level.faible => l10n.low,
      Level.moyen => l10n.medium,
      Level.fort => l10n.high,
    };
    final energy = switch (student.energy) {
      Energy.calme => l10n.calm,
      Energy.modere => l10n.moderate,
      Energy.agite => l10n.restless,
    };
    final size = switch (student.size) {
      StudentSize.petit => l10n.small,
      StudentSize.moyen => l10n.medium,
      StudentSize.grand => l10n.tall,
    };
    return '${l10n.attributeLevel(level)} · ${l10n.attributeEnergy(energy)}\n'
        '${l10n.attributeSize(size)}'
        '${student.poorEyesight ? ' · ${l10n.poorEyesight}' : ''}';
  }

  PdfColor? _genderColor(Gender gender, GenderColorPalette palette) {
    if (gender == Gender.autre) return null;
    final value = switch (palette) {
      GenderColorPalette.violetAmbre => _paletteColor(
        gender,
        boy: 0xFF534AB7,
        girl: 0xFFBA7517,
      ),
      GenderColorPalette.tealCorail => _paletteColor(
        gender,
        boy: 0xFF0F6E56,
        girl: 0xFFD85A30,
      ),
      GenderColorPalette.bleuRoseAdouci => _paletteColor(
        gender,
        boy: 0xFF185FA5,
        girl: 0xFF993556,
      ),
      GenderColorPalette.bleuOrange => _paletteColor(
        gender,
        boy: 0xFF1F6FB2,
        girl: 0xFFC2660D,
      ),
      GenderColorPalette.vertRose => _paletteColor(
        gender,
        boy: 0xFF3B6D11,
        girl: 0xFF99244B,
      ),
    };
    return PdfColor(
      ((value >> 16) & 0xFF) / 255,
      ((value >> 8) & 0xFF) / 255,
      (value & 0xFF) / 255,
    );
  }

  int _paletteColor(Gender gender, {required int boy, required int girl}) =>
      switch (gender) {
        Gender.garcon => boy,
        Gender.fille => girl,
        Gender.autre => throw ArgumentError.value(gender, 'gender'),
      };

  String _safeFilename(String value) {
    final collapsed = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-');
    return collapsed.isEmpty ? 'plan-de-classe' : collapsed;
  }
}
