\
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:intl/intl.dart';

void main() {
  runApp(ChesnayaCenaApp());
}

class ChesnayaCenaApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Честная цена (улучшенная)',
      theme: ThemeData(
        primarySwatch: Colors.green,
      ),
      home: HomePage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class ProductEntry {
  final String name;
  final double price;
  final double amount;
  final String unit;
  final File? image;
  final DateTime timestamp;

  ProductEntry({
    required this.name,
    required this.price,
    required this.amount,
    required this.unit,
    this.image,
  }) : timestamp = DateTime.now();

  double pricePerStandard() {
    // returns price per kg or per liter (both treated as per 1.0)
    if (unit == 'kg') return price / amount;
    if (unit == 'g') return price / (amount / 1000.0);
    if (unit == 'l') return price / amount;
    if (unit == 'ml') return price / (amount / 1000.0);
    // pcs - cannot compute without weight; return price as-is for comparison but mark
    return price;
  }

  String displayUnit() {
    return unit == 'g' ? 'г' : unit == 'kg' ? 'кг' : unit == 'ml' ? 'мл' : unit == 'l' ? 'л' : unit;
  }
}

class HomePage extends StatefulWidget {
  @override
  _HomePageState createState() => _HomePageState();
}

// Improved parser heuristics + immediate editable preview after OCR.
class _HomePageState extends State<HomePage> {
  final ImagePicker _picker = ImagePicker();
  final TextRecognizer _textRecognizer = TextRecognizer();
  bool processing = false;
  String note = '';

  List<ProductEntry> session = [];

  @override
  void dispose() {
    _textRecognizer.close();
    super.dispose();
  }

  Future<void> _scanPhoto() async {
    final XFile? picked = await _picker.pickImage(source: ImageSource.camera, imageQuality: 80);
    if (picked == null) return;
    setState(() {
      processing = true;
      note = 'Распознаю текст...';
    });

    final input = InputImage.fromFilePath(picked.path);
    final recognized = await _textRecognizer.processImage(input);
    final rawText = recognized.text;
    // improved parse: extract multiple candidates and allow user to pick/edit
    final candidates = _extractCandidates(rawText);

    setState(() {
      processing = false;
    });

    // Show preview editor with candidates prefilled
    await showDialog(
      context: context,
      builder: (_) => EditableResultDialog(
        imageFile: File(picked.path),
        candidates: candidates,
        onSave: (entry) {
          setState(() {
            session.add(entry);
          });
        },
      ),
    );
  }

  // Extract candidate price/unit/name triples from text using multiple heuristics
  List<Map<String, dynamic>> _extractCandidates(String text) {
    final lines = text.split(RegExp(r'\r?\n')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

    // Combine lines into search zones
    final zones = <String>[];
    for (int i = 0; i < lines.length; i++) {
      final window = lines.sublist(max(0, i - 1), min(lines.length, i + 2)).join(' ');
      zones.add(window);
    }
    zones.add(lines.join(' ')); // full text

    final List<Map<String, dynamic>> found = [];

    // regexes
    final priceSym = RegExp(r'(\d+[.,]?\d{0,2})\s*(?:₽|руб|р\b|RUB)', caseSensitive: false);
    final priceAny = RegExp(r'(\d+[.,]?\d{1,2})'); // fallback
    final unitRegex = RegExp(r'(\d+[.,]?\d*)\s*(кг|kg|г|гр|g|л|л\.|l|мл|ml|шт|pcs|piece|упак)', caseSensitive: false);

    for (final z in zones) {
      // find price with symbol first
      final mPrice = priceSym.firstMatch(z);
      double? price;
      if (mPrice != null) {
        price = double.tryParse(mPrice.group(1)!.replaceAll(',', '.'));
      } else {
        // fallback: choose largest number as candidate price
        final nums = priceAny.allMatches(z).map((m) => double.tryParse(m.group(1)!.replaceAll(',', '.')) ?? 0.0).toList();
        if (nums.isNotEmpty) {
          price = nums.reduce(max);
        }
      }

      final mUnit = unitRegex.firstMatch(z);
      double? amount;
      String? unit;
      if (mUnit != null) {
        amount = double.tryParse(mUnit.group(1)!.replaceAll(',', '.'));
        final raw = mUnit.group(2)!.toLowerCase();
        unit = _mapUnit(raw);
      }

      final name = _extractNameFromZone(z);

      if (price != null && amount != null && unit != null) {
        found.add({'price': price, 'amount': amount, 'unit': unit, 'name': name, 'zone': z});
      } else if (price != null && (amount == null || unit == null)) {
        // price-only candidate (user will edit)
        found.add({'price': price, 'amount': null, 'unit': null, 'name': name, 'zone': z});
      }
    }

    // Deduplicate and keep top 5
    final unique = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final c in found) {
      final key = '${c['price']}_${c['amount'] ?? ''}_${c['unit'] ?? ''}_${c['name']}';
      if (!unique.contains(key)) {
        unique.add(key);
        out.add(c);
      }
      if (out.length >= 6) break;
    }

    // If nothing found, add one default empty candidate to let user input manually
    if (out.isEmpty) {
      out.add({'price': null, 'amount': null, 'unit': null, 'name': _fallbackName(text), 'zone': text});
    }

    return out;
  }

  String _mapUnit(String raw) {
    raw = raw.replaceAll('.', '').toLowerCase();
    if (raw.contains('кг') || raw == 'kg') return 'kg';
    if (raw.contains('г') || raw.contains('гр')) return 'g';
    if (raw.contains('л') || raw == 'l' || raw.contains('литр')) return 'l';
    if (raw.contains('мл') || raw == 'ml') return 'ml';
    if (raw.contains('шт') || raw.contains('pcs') || raw.contains('piece')) return 'pcs';
    if (raw.contains('упак')) return 'pcs';
    return raw;
  }

  String _extractNameFromZone(String zone) {
    // choose the longest alphabetic substring without digits and currency symbols
    final lines = zone.split(RegExp(r'\s+'));
    final words = lines.where((w) => !RegExp(r'^\d').hasMatch(w)).toList();
    final filtered = words.where((w) => !RegExp(r'(₽|руб|р|kg|кг|л|мл|г|гр|ml|pcs|шт)').hasMatch(w.toLowerCase())).toList();
    if (filtered.isEmpty) return 'Товар';
    // pick first 3 words as a name
    return filtered.take(3).join(' ');
  }

  String _fallbackName(String text) {
    final m = RegExp(r'[А-Яа-яA-Za-z]{3,}').firstMatch(text);
    if (m != null) return m.group(0)!;
    return 'Товар';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Честная цена — улучшенная версия'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Наведи камеру на ценник и сфотографируй', style: TextStyle(fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Row(children: [
                    ElevatedButton.icon(onPressed: _scanPhoto, icon: Icon(Icons.camera_alt), label: Text('Сфотографировать')),
                    SizedBox(width: 8),
                    OutlinedButton.icon(onPressed: () {
                      // show session page
                      Navigator.push(context, MaterialPageRoute(builder: (_) => SessionPage(products: session)));
                    }, icon: Icon(Icons.list), label: Text('Сессия (${session.length})')),
                  ]),
                  if (processing) ...[
                    SizedBox(height: 8),
                    LinearProgressIndicator(),
                    SizedBox(height: 8),
                    Text(note),
                  ]
                ]),
              ),
            ),
            SizedBox(height: 12),
            Expanded(child: session.isEmpty ? Center(child: Text('Пока нет добавленных товаров')) : ListView.builder(
              itemCount: session.length,
              itemBuilder: (_, i) {
                final p = session[i];
                return Card(
                  child: ListTile(
                    leading: p.image != null ? Image.file(p.image!, width: 56, height: 56, fit: BoxFit.cover) : null,
                    title: Text(p.name),
                    subtitle: Text('${NumberFormat('#,##0.##','ru_RU').format(p.price)} ₽ — ${p.amount} ${p.displayUnit()}'),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('${NumberFormat('#,##0.##','ru_RU').format(p.pricePerStandard())} ₽/кг'),
                        SizedBox(height: 6),
                        IconButton(icon: Icon(Icons.delete), onPressed: () {
                          setState(() { session.removeAt(i); });
                        })
                      ],
                    ),
                  ),
                );
              },
            ))
          ],
        ),
      ),
    );
  }
}

class EditableResultDialog extends StatefulWidget {
  final File imageFile;
  final List<Map<String, dynamic>> candidates;
  final void Function(ProductEntry) onSave;

  EditableResultDialog({required this.imageFile, required this.candidates, required this.onSave});

  @override
  _EditableResultDialogState createState() => _EditableResultDialogState();
}

class _EditableResultDialogState extends State<EditableResultDialog> {
  int selected = 0;

  // controllers for editable fields
  late TextEditingController nameCtl;
  late TextEditingController priceCtl;
  late TextEditingController amountCtl;
  String unit = 'g';

  @override
  void initState() {
    super.initState();
    _applyCandidate(0);
  }

  void _applyCandidate(int idx) {
    final c = widget.candidates[idx];
    nameCtl = TextEditingController(text: c['name']?.toString() ?? 'Товар');
    priceCtl = TextEditingController(text: c['price'] != null ? c['price'].toString() : '');
    amountCtl = TextEditingController(text: c['amount'] != null ? c['amount'].toString() : '');
    unit = c['unit']?.toString() ?? 'g';
  }

  String _mapUnitToDisplay(String raw) {
    switch(raw) {
      case 'kg': return 'кг';
      case 'g': return 'г';
      case 'l': return 'л';
      case 'ml': return 'мл';
      case 'pcs': return 'шт';
      default: return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.candidates[selected];
    return AlertDialog(
      title: Text('Проверьте и отредактируйте распознавание'),
      content: SingleChildScrollView(
        child: Column(
          children: [
            Image.file(widget.imageFile, height: 140, fit: BoxFit.cover),
            SizedBox(height: 8),
            if (widget.candidates.length > 1) Wrap(children: List.generate(widget.candidates.length, (i) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal:4.0),
                child: ChoiceChip(
                  label: Text('Вариант ${i+1}'),
                  selected: selected==i,
                  onSelected: (v) {
                    if (!v) return;
                    setState(() {
                      selected = i;
                      _applyCandidate(i);
                    });
                  },
                ),
              );
            })),
            SizedBox(height: 8),
            TextField(controller: nameCtl, decoration: InputDecoration(labelText: 'Название товара')),
            Row(children: [
              Expanded(child: TextField(controller: priceCtl, decoration: InputDecoration(labelText: 'Цена (₽)'), keyboardType: TextInputType.numberWithOptions(decimal: true))),
              SizedBox(width: 8),
              Expanded(child: TextField(controller: amountCtl, decoration: InputDecoration(labelText: 'Вес/объём'), keyboardType: TextInputType.numberWithOptions(decimal: true))),
              SizedBox(width: 8),
              DropdownButton<String>(value: unit, items: ['g','kg','ml','l','pcs'].map((u) => DropdownMenuItem(child: Text(_mapUnitToDisplay(u)), value: u)).toList(), onChanged: (v) {
                if (v == null) return;
                setState(() { unit = v; });
              })
            ]),
            SizedBox(height: 8),
            Text('Зона распознавания:'),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300)),
              child: Text(c['zone']?.toString() ?? '', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Отмена')),
        ElevatedButton(onPressed: () {
          final name = nameCtl.text.isEmpty ? 'Товар' : nameCtl.text;
          final price = double.tryParse(priceCtl.text.replaceAll(',', '.')) ?? 0.0;
          final amount = double.tryParse(amountCtl.text.replaceAll(',', '.')) ?? 0.0;
          final entry = ProductEntry(name: name, price: price, amount: amount, unit: unit, image: widget.imageFile);
          widget.onSave(entry);
          Navigator.pop(context);
        }, child: Text('Сохранить'))
      ],
    );
  }
}

class SessionPage extends StatelessWidget {
  final List<ProductEntry> products;
  SessionPage({required this.products});

  @override
  Widget build(BuildContext context) {
    // group by first word
    final map = <String, List<ProductEntry>>{};
    for (final p in products) {
      final key = p.name.split(' ').first.toLowerCase();
      map.putIfAbsent(key, () => []).add(p);
    }

    return Scaffold(
      appBar: AppBar(title: Text('Сравнение сессии')),
      body: ListView(
        children: map.entries.map((e) => _groupCard(e.key, e.value)).toList(),
      ),
    );
  }

  Widget _groupCard(String key, List<ProductEntry> items) {
    ProductEntry? best;
    for (final i in items) {
      if (best == null || i.pricePerStandard() < best.pricePerStandard()) best = i;
    }

    return Card(
      margin: EdgeInsets.all(10),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_prettyKey(key)} — ${items.length}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          SizedBox(height: 8),
          ...items.map((p) => ListTile(
            leading: p.image != null ? Image.file(p.image!, width: 56, height: 56, fit: BoxFit.cover) : null,
            title: Text(p.name),
            subtitle: Text('${NumberFormat('#,##0.##','ru_RU').format(p.price)} ₽ — ${p.amount} ${p.displayUnit()}'),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('${NumberFormat('#,##0.##','ru_RU').format(p.pricePerStandard())} ₽/кг'),
                if (best == p) Padding(padding: EdgeInsets.only(top:6.0), child: Icon(Icons.emoji_events, color: Colors.amber))
              ],
            ),
          ))
        ]),
      ),
    );
  }

  String _prettyKey(String k) {
    if (k.isEmpty) return 'Товар';
    return k[0].toUpperCase() + k.substring(1);
  }
}
