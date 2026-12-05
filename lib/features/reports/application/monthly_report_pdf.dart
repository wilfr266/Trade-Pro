import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../domain/report_period.dart';
import 'snapshot_financials.dart';

class MonthlyReportPdf {
  static Future<File> generate({
    required ShopSnapshot snapshot,
    required ReportPeriod period,
    Uint8List? logoBytes,
  }) async {
    final pdf = pw.Document();
    final summary = summarizeSnapshot(snapshot, period);
    final sales = snapshot.sales.values.where((sale) {
      if (!sale.isValidated && !sale.isCancelled) return false;
      return period.containsDay(sale.saleDate);
    }).toList()..sort((a, b) => a.saleDate.compareTo(b.saleDate));
    final payments = snapshot.payments.where((payment) {
      return payment.status == 'confirmed' &&
          period.containsDay(payment.paidAt);
    }).toList()..sort((a, b) => a.paidAt.compareTo(b.paidAt));

    final money = NumberFormat.currency(
      locale: 'fr_FR',
      symbol: 'FCFA',
      decimalDigits: 0,
    );
    final settings = snapshot.settings;
    final periodLabel = DateFormat('MMMM yyyy', 'fr_FR').format(period.from);

    pw.Widget header() => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (logoBytes != null)
              pw.Container(
                width: 70,
                height: 70,
                child: pw.Image(
                  pw.MemoryImage(logoBytes),
                  fit: pw.BoxFit.contain,
                ),
              ),
            pw.SizedBox(width: logoBytes == null ? 0 : 16),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    settings.businessName ?? 'Trade Pro',
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if (settings.address != null) pw.Text(settings.address!),
                  if (settings.locality != null) pw.Text(settings.locality!),
                  if (settings.phone != null) pw.Text(settings.phone!),
                  if (settings.contactEmail != null)
                    pw.Text(settings.contactEmail!),
                ],
              ),
            ),
            pw.Text(
              periodLabel,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Divider(),
      ],
    );

    pw.Widget metric(String label, num value) => pw.Container(
      width: 130,
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(height: 4),
          pw.Text(
            money.format(value),
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (context) => header(),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.bottomRight,
          child: pw.Text(
            'Généré le ${DateFormat('dd/MM/yyyy HH:mm', 'fr_FR').format(DateTime.now())} - Page ${context.pageNumber}/${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ),
        build: (context) => [
          pw.Text(
            'Rapport mensuel',
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          pw.Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              metric('Ventes', summary.salesCount),
              metric('Chiffre d’affaires net', summary.revenue),
              metric('Coût des marchandises', summary.costOfGoodsSold),
              metric('Bénéfice brut', summary.grossProfit),
              metric('Dépenses', summary.expenses),
              metric('Bénéfice net estimé', summary.netProfit),
              metric('Encaissements', summary.cashIn),
              metric('Flux de trésorerie', summary.netCashFlow),
            ],
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Détail des ventes',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Réf.',
              'Date',
              'Montant',
              'Encaisse',
              'Solde',
              'Statut',
            ],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            data: [
              for (final sale in sales)
                [
                  sale.documentNumber ?? sale.id.substring(0, 8),
                  DateFormat('dd/MM HH:mm', 'fr_FR').format(sale.saleDate),
                  money.format(sale.totalAmount),
                  money.format(sale.paidAmount),
                  money.format(sale.balanceDue),
                  sale.isCancelled ? 'Annulée' : sale.status,
                ],
            ],
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Produits vendus',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const ['Produit', 'Quantité', 'Montant'],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            data: _soldProducts(snapshot, period, sales, money),
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Paiements reçus',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const ['Date', 'Montant', 'Mode', 'Référence'],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            data: [
              for (final payment in payments)
                [
                  DateFormat(
                    'dd/MM/yyyy HH:mm',
                    'fr_FR',
                  ).format(payment.paidAt),
                  money.format(payment.amount),
                  payment.method,
                  payment.reference ?? '-',
                ],
            ],
          ),
        ],
      ),
    );

    final bytes = await pdf.save();
    final directory = await getApplicationDocumentsDirectory();
    final fileName =
        'TRADE_PRO_RAPPORT_MENSUEL_${period.from.year}_${period.from.month.toString().padLeft(2, '0')}.pdf';
    final file = File('${directory.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static Future<void> share(File file) => SharePlus.instance.share(
    ShareParams(files: [XFile(file.path)], text: 'Rapport mensuel Trade Pro'),
  );

  static List<List<String>> _soldProducts(
    ShopSnapshot snapshot,
    ReportPeriod period,
    List<Sale> sales,
    NumberFormat money,
  ) {
    final quantities = <String, num>{};
    final totals = <String, num>{};
    for (final sale in sales) {
      if (sale.isCancelled) continue;
      for (final item in sale.items) {
        final name =
            item.productName ??
            snapshot.products[item.productId]?.name ??
            'Produit';
        quantities[name] = (quantities[name] ?? 0) + item.quantity;
        totals[name] = (totals[name] ?? 0) + item.lineTotal;
      }
    }
    final rows = <List<String>>[
      for (final entry in quantities.entries)
        [entry.key, '${entry.value}', money.format(totals[entry.key] ?? 0)],
    ];
    rows.sort((a, b) => b[1].compareTo(a[1]));
    return rows;
  }
}
