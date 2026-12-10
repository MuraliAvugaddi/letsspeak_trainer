// =====================================================================
// 📄 STUDY MATERIAL READER (trainer app on a LAPTOP / Chrome)
// Same reader as the student website (speakwithsurendraweb) → looks the same.
// Phones keep using the phone PDF viewer (PdfViewerScreen).
//
// Our own reader instead of a ready-made viewer, so zoom works the same
// everywhere:
//   • laptop  → − / + buttons, "Fit" button, trackpad pinch, Ctrl + mouse wheel
//   • phone   → pinch with two fingers, or the − / + buttons
//   • scroll  → mouse wheel / finger, like any web page
//
// How it works:
//   1. The PDF bytes are opened with pdf.js (through the pdfx package).
//   2. Each page is drawn into a picture only when it scrolls into view.
//   3. Zoom just changes the page width. After you stop zooming, the
//      visible pages are drawn again at the new size so text stays sharp.
// There is no download / print button (lessons stay inside the website).
//
// Give it ONE of:
//   • assetPath → a PDF inside the website (Stage 1–4 lessons)
//   • load      → bytes from the internet (admin uploads)
// =====================================================================
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdfx/pdfx.dart';


class WebPdfViewer extends StatefulWidget {
  final String title;
  final String subtitle;
  final String? assetPath;
  final Future<Uint8List?> Function()? load;

  const WebPdfViewer({
    super.key,
    required this.title,
    this.subtitle = '',
    this.assetPath,
    this.load,
  }) : assert(assetPath != null || load != null);

  @override
  State<WebPdfViewer> createState() => _WebPdfViewerState();
}

// trainer brand colours (same as the rest of the trainer app)
const Color _navy = Color(0xFF155A88);
const Color _text = Color(0xFF123B57);
const Color _errorColor = Color(0xFFE45757);

class _WebPdfViewerState extends State<WebPdfViewer> {
  static const double _minZoom = 0.6;
  static const double _maxZoom = 3.0;
  static const double _gap = 14; // space between pages

  PdfDocument? _doc;
  List<Size> _sizes = const []; // size of each page (PDF points)
  bool _loading = true;
  String _error = '';

  double _zoom = 1.0; // 1.0 = page fits the reading width
  double _renderZoom = 1.0; // zoom the pictures were drawn at (updates after zooming stops)
  Timer? _settle;
  int _page = 1;

  final ScrollController _vScroll = ScrollController();
  final ScrollController _hScroll = ScrollController();

  // two-finger pinch on phones
  final Map<int, Offset> _touches = {};
  double? _pinchStartDist;
  double _pinchStartZoom = 1.0;

  // drawn pages: "page@width" → picture
  final Map<String, Uint8List> _cache = {};
  final Map<String, Future<Uint8List?>> _drawing = {};
  Future<void> _queue = Future.value(); // pdf.js draws one page at a time

  @override
  void initState() {
    super.initState();
    _vScroll.addListener(_trackPage);
    _open();
  }

  @override
  void dispose() {
    _settle?.cancel();
    _vScroll.dispose();
    _hScroll.dispose();
    _doc?.close();
    super.dispose();
  }

  // ------------------------------------------------------------------
  // open
  // ------------------------------------------------------------------
  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      Uint8List? b;
      if (widget.assetPath != null) {
        final data = await rootBundle.load(widget.assetPath!);
        b = data.buffer.asUint8List();
      } else {
        b = await widget.load!();
      }
      if (b == null || b.isEmpty) throw Exception('empty');

      // pdf.js keeps the bytes it is given → hand it a copy
      final doc = await PdfDocument.openData(Uint8List.fromList(b));
      final sizes = <Size>[];
      for (var i = 1; i <= doc.pagesCount; i++) {
        final p = await doc.getPage(i);
        sizes.add(Size(p.width, p.height));
        await p.close();
      }
      if (!mounted) {
        doc.close();
        return;
      }
      _doc?.close();
      _cache.clear();
      _drawing.clear();
      setState(() {
        _doc = doc;
        _sizes = sizes;
        _loading = false;
      });
    } catch (e) {
      debugPrint('📄 pdf open: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'This lesson could not be opened. Check your internet and try again.';
      });
    }
  }

  // ------------------------------------------------------------------
  // drawing pages
  // ------------------------------------------------------------------
  Future<Uint8List?> _draw(int page, double width) {
    final w = (width / 200).ceil() * 200.0; // reuse pictures for small width changes
    final key = '$page@${w.toInt()}';
    final have = _cache[key];
    if (have != null) return Future.value(have);
    return _drawing[key] ??= () {
      final done = Completer<Uint8List?>();
      _queue = _queue.then((_) async {
        try {
          final doc = _doc;
          if (doc == null || !mounted) return done.complete(null);
          final p = await doc.getPage(page);
          final size = _sizes[page - 1];
          final img = await p.render(
            width: w,
            height: w * size.height / size.width,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#ffffff',
            quality: 92,
          );
          await p.close();
          if (img != null) _cache[key] = img.bytes;
          done.complete(img?.bytes);
        } catch (e) {
          debugPrint('📄 draw page $page: $e');
          done.complete(null);
        } finally {
          _drawing.remove(key);
        }
      });
      return done.future;
    }();
  }

  // ------------------------------------------------------------------
  // zoom
  // ------------------------------------------------------------------
  void _setZoom(double z) {
    final nz = z.clamp(_minZoom, _maxZoom);
    if ((nz - _zoom).abs() < 0.001) return;
    // keep the same spot of the lesson on screen while zooming
    final ratio = nz / _zoom;
    final v = _vScroll.hasClients ? _vScroll.offset : 0.0;
    setState(() => _zoom = nz);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_vScroll.hasClients) {
        _vScroll.jumpTo((v * ratio).clamp(0.0, _vScroll.position.maxScrollExtent));
      }
    });
    // draw sharp pictures once zooming stops
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 280), () {
      if (mounted) setState(() => _renderZoom = _zoom);
    });
  }

  void _zoomIn() => _setZoom(_zoom * 1.25);
  void _zoomOut() => _setZoom(_zoom / 1.25);
  void _fit() => _setZoom(1.0);

  void _onSignal(PointerSignalEvent e) {
    if (e is PointerScaleEvent) {
      // trackpad pinch / Ctrl + wheel in the browser
      _setZoom(_zoom * e.scale);
    } else if (e is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
      _setZoom(_zoom * (e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1));
    }
  }

  void _onDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    _touches[e.pointer] = e.position;
    if (_touches.length == 2) {
      final p = _touches.values.toList();
      _pinchStartDist = (p[0] - p[1]).distance;
      _pinchStartZoom = _zoom;
      setState(() {}); // stop scrolling while pinching
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    _touches[e.pointer] = e.position;
    final start = _pinchStartDist;
    if (_touches.length == 2 && start != null && start > 0) {
      final p = _touches.values.toList();
      _setZoom(_pinchStartZoom * (p[0] - p[1]).distance / start);
    }
  }

  void _onUp(PointerEvent e) {
    final wasPinch = _touches.length == 2;
    _touches.remove(e.pointer);
    if (_touches.length < 2) _pinchStartDist = null;
    if (wasPinch) setState(() {});
  }

  // ------------------------------------------------------------------
  // page number while scrolling
  // ------------------------------------------------------------------
  double _pageWidth = 0;

  void _trackPage() {
    if (_sizes.isEmpty || _pageWidth <= 0) return;
    final mid = _vScroll.offset + (_vScroll.position.viewportDimension / 3);
    double y = _gap;
    var n = 1;
    for (var i = 0; i < _sizes.length; i++) {
      final h = _pageWidth * _sizes[i].height / _sizes[i].width;
      if (mid < y + h + _gap) {
        n = i + 1;
        break;
      }
      y += h + _gap;
      n = i + 1;
    }
    if (n != _page) setState(() => _page = n);
  }

  // ------------------------------------------------------------------
  // UI
  // ------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF121A21) : const Color(0xFFEEF1F4);

    return Scaffold(
      backgroundColor: bg,
      body: Column(
        children: [
          _header(isDark),
          Expanded(child: _body(bg)),
        ],
      ),
    );
  }

  Widget _header(bool isDark) {
    final bar = isDark ? const Color(0xFF0F1A23) : Colors.white;
    final fg = isDark ? Colors.white : _text;
    final muted = isDark ? Colors.white60 : const Color(0xFF6B7785);
    final ready = _doc != null && _error.isEmpty && !_loading;
    final narrow = MediaQuery.sizeOf(context).width < 560;

    return Material(
      color: bar,
      elevation: 0,
      child: Container(
        height: 60,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFE1E6EB))),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              onPressed: () => Get.back(),
              icon: Icon(Icons.arrow_back_rounded, color: fg),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(color: fg, fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                  if (ready || widget.subtitle.isNotEmpty)
                    Text(
                      [
                        if (widget.subtitle.isNotEmpty) widget.subtitle,
                        if (ready) 'Page $_page of ${_sizes.length}',
                      ].join(' · '),
                      style: GoogleFonts.poppins(color: muted, fontSize: 11.5),
                    ),
                ],
              ),
            ),
            if (ready) ...[
              _toolButton(Icons.remove_rounded, 'Zoom out', _zoom > _minZoom ? _zoomOut : null, fg),
              if (!narrow)
                SizedBox(
                  width: 52,
                  child: Text(
                    '${(_zoom * 100).round()}%',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(color: fg, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              _toolButton(Icons.add_rounded, 'Zoom in', _zoom < _maxZoom ? _zoomIn : null, fg),
              _toolButton(Icons.fit_screen_outlined, 'Fit to width', (_zoom - 1).abs() > 0.01 ? _fit : null, fg),
              const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    );
  }

  Widget _toolButton(IconData icon, String tip, VoidCallback? onTap, Color fg) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        icon: Icon(icon, size: 22),
        color: fg,
        disabledColor: fg.withValues(alpha: 0.3),
      );

  Widget _body(Color bg) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: _navy)),
            const SizedBox(height: 14),
            Text('Opening lesson…', style: GoogleFonts.poppins(fontSize: 13)),
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 42, color: _errorColor),
              const SizedBox(height: 12),
              Text(_error, textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 13.5)),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _open, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final viewW = box.maxWidth;
        final side = viewW < 600 ? 8.0 : 24.0;
        final fitW = math.min(viewW - side * 2, 880.0); // readable width at 100 %
        final pageW = fitW * _zoom;
        final renderW = fitW * _renderZoom * MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
        _pageWidth = pageW;
        final contentW = math.max(viewW, pageW + side * 2);
        final pinching = _touches.length >= 2;

        final list = ListView.builder(
          controller: _vScroll,
          physics: pinching ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.symmetric(vertical: _gap),
          itemCount: _sizes.length,
          itemBuilder: (context, i) {
            final s = _sizes[i];
            final h = pageW * s.height / s.width;
            return Padding(
              padding: const EdgeInsets.only(bottom: _gap),
              child: Center(
                child: Container(
                  width: pageW,
                  height: h,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0x14000000)),
                    boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 1))],
                  ),
                  child: _PageImage(
                    key: ValueKey('p${i + 1}'),
                    draw: () => _draw(i + 1, renderW),
                    drawKey: '${i + 1}@${(renderW / 200).ceil()}',
                  ),
                ),
              ),
            );
          },
        );

        return Listener(
          onPointerSignal: _onSignal,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          // trackpad pinch (Mac / Windows precision touchpad)
          onPointerPanZoomStart: (_) => _pinchStartZoom = _zoom,
          onPointerPanZoomUpdate: (e) {
            if ((e.scale - 1).abs() > 0.01) _setZoom(_pinchStartZoom * e.scale);
          },
          child: Scrollbar(
            controller: _hScroll,
            notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              physics: pinching ? const NeverScrollableScrollPhysics() : null,
              child: SizedBox(
                width: contentW,
                height: box.maxHeight,
                child: Scrollbar(controller: _vScroll, child: list),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One page picture. Keeps showing the old picture while a sharper one is drawn.
class _PageImage extends StatefulWidget {
  final Future<Uint8List?> Function() draw;
  final String drawKey;
  const _PageImage({super.key, required this.draw, required this.drawKey});

  @override
  State<_PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<_PageImage> {
  Uint8List? _bytes;
  String _key = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_PageImage old) {
    super.didUpdateWidget(old);
    if (old.drawKey != widget.drawKey) _load();
  }

  Future<void> _load() async {
    final k = widget.drawKey;
    _key = k;
    final b = await widget.draw();
    if (!mounted || _key != k || b == null) return;
    setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b == null) {
      return const Center(
        child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFB8C2CC))),
      );
    }
    return Image.memory(b, fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium);
  }
}
