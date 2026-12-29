import 'package:letsspeak_trainer/services/material_cache.dart'; // 📥 saved on the phone
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:letsspeak_trainer/screens/web_pdf_viewer.dart'; // 🌐 laptop: same reader as the student website
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:get/get.dart'; // Obx: live download progress
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

class PdfViewerScreen extends StatefulWidget {
  final String fileName;
  final String stageFolder;

  /// 📚 PDF uploaded by the admin (server). When set, it is downloaded
  /// instead of reading the app's built-in assets.
  final String? url;
  final int version;

  /// 📥 lesson id from the server → uses the copy saved by MaterialCache (opens offline)
  final String? lessonId;

  const PdfViewerScreen({
    super.key,
    required this.fileName,
    required this.stageFolder,
    this.url,
    this.version = 1,
    this.lessonId,
  });

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  // ============================================================
  // LETSSPEAK BRAND COLORS
  // ============================================================

  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color blue = Color(0xFF2C6F9F);

  static const Color teal = Color(0xFF28C2C2);
  static const Color yellow = Color(0xFFF7DF55);
  static const Color periwinkle = Color(0xFF7CA4D8);

  static const Color background = Color(0xFFE8F2F8);
  static const Color backgroundDark = Color(0xFFD9EAF3);

  static const Color errorRed = Color(0xFFE45757);

  String? localPdfPath;

  bool isLoading = true;

  String errorMessage = '';

  int currentPage = 0;

  int totalPages = 0;

  @override
  void initState() {
    super.initState();

    if (kIsWeb) return; // 🌐 laptop: WebPdfViewer loads the PDF itself
    _loadPdfFromAsset();
  }

  /// same folder rules as the phone version (stage1 → satge1 …)
  String _assetPath() {
    String cleanFileName = widget.fileName.trim();
    if (cleanFileName.toLowerCase().endsWith('.pdf')) {
      cleanFileName = cleanFileName.substring(0, cleanFileName.length - 4);
    }
    String folder = widget.stageFolder.trim();
    if (!folder.toLowerCase().contains('hindi')) {
      final cleanFolder = folder.toLowerCase().replaceAll(' ', '');
      if (cleanFolder == 'stage1') {
        folder = 'satge1';
      } else if (cleanFolder == 'stage2') {
        folder = 'satge2';
      } else if (cleanFolder == 'stage3') {
        folder = 'satge3';
      } else if (cleanFolder == 'stage4') {
        folder = 'stage4';
      }
    }
    return 'assets/images/$folder/$cleanFileName.pdf';
  }

  // ============================================================
  // LOAD PDF
  // ============================================================

  Future<void> _loadPdfFromAsset() async {
    if ((widget.url ?? '').startsWith('http')) return _loadPdfFromUrl();
    try {
      String cleanFileName = widget.fileName.trim();

      if (cleanFileName.toLowerCase().endsWith('.pdf')) {
        cleanFileName = cleanFileName.substring(0, cleanFileName.length - 4);
      }

      String folder = widget.stageFolder.trim();

      // Only remap English folders; preserve Hindi nested directory structures intact
      if (!folder.toLowerCase().contains('hindi')) {
        String cleanFolder = folder.toLowerCase().replaceAll(' ', '');
        if (cleanFolder == 'stage1') {
          folder = 'satge1';
        } else if (cleanFolder == 'stage2') {
          folder = 'satge2';
        } else if (cleanFolder == 'stage3') {
          folder = 'satge3';
        } else if (cleanFolder == 'stage4') {
          folder = 'stage4';
        }
      }

      final String assetPath = 'assets/images/$folder/$cleanFileName.pdf';

      debugPrint('Attempting to load PDF from asset: $assetPath');

      final ByteData data = await rootBundle.load(assetPath);

      final List<int> bytes = data.buffer.asUint8List();

      final Directory tempDir = await getTemporaryDirectory();

      final File tempFile = File('${tempDir.path}/$cleanFileName.pdf');

      await tempFile.writeAsBytes(bytes, flush: true);

      if (!mounted) return;

      setState(() {
        localPdfPath = tempFile.path;
        isLoading = false;
        errorMessage = '';
      });
    } catch (e) {
      debugPrint('PDF Load Error: $e');

      if (!mounted) return;

      setState(() {
        errorMessage =
            'We could not open this PDF.\n\n'
            'Please check that the file exists '
            'inside the selected stage folder.\n\n'
            'Error: $e';

        isLoading = false;
      });
    }
  }

  /// Downloads once and keeps a copy, so re-opening the same lesson is instant.
  Future<void> _loadPdfFromUrl() async {
    // 📥 saved in the background already (or download it now, shared with the list)
    if (widget.lessonId != null && widget.lessonId!.isNotEmpty) {
      final f = await MaterialCache.ensure(widget.lessonId!, widget.version, widget.url!);
      if (!mounted) return;
      if (f != null) {
        setState(() {
          localPdfPath = f.path;
          isLoading = false;
          errorMessage = '';
        });
        return;
      }
      // download stopped (no internet for 20 s) → say so now, don't wait again
      setState(() {
        errorMessage = 'Could not download this PDF.\n\nYour internet is slow or off. Tap Try again.';
        isLoading = false;
      });
      return;
    }
    try {
      final dir = await getApplicationSupportDirectory();
      final safe = widget.fileName.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      final file = File('${dir.path}/materials/${safe}_v${widget.version}.pdf');
      if (!await file.exists() || await file.length() < 100) {
        final res = await http.get(Uri.parse(widget.url!)).timeout(const Duration(seconds: 60));
        if (res.statusCode != 200 || res.bodyBytes.length < 100) {
          throw 'Download failed (${res.statusCode})';
        }
        await file.parent.create(recursive: true);
        await file.writeAsBytes(res.bodyBytes, flush: true);
      }
      if (!mounted) return;
      setState(() {
        localPdfPath = file.path;
        isLoading = false;
        errorMessage = '';
      });
    } catch (e) {
      debugPrint('PDF Download Error: $e');
      if (!mounted) return;
      setState(() {
        errorMessage = 'We could not download this PDF.\n\nPlease check your internet and try again.';
        isLoading = false;
      });
    }
  }

  // ============================================================
  // RELOAD
  // ============================================================

  Future<void> _reloadPdf() async {
    setState(() {
      isLoading = true;
      errorMessage = '';
      localPdfPath = null;
      currentPage = 0;
      totalPages = 0;
    });

    await _loadPdfFromAsset();
  }

  // ============================================================
  // MAIN BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    // 🌐 laptop (Chrome): same reader as the student website
    //    (header with "Page 1 of 3", − 100% + zoom, Fit)
    if (kIsWeb) {
      final u = widget.url ?? '';
      return u.startsWith('http')
          ? WebPdfViewer(
              title: widget.fileName,
              subtitle: widget.stageFolder,
              load: () async {
                final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 60));
                return r.statusCode == 200 ? r.bodyBytes : null;
              },
            )
          : WebPdfViewer(
              title: widget.fileName,
              subtitle: widget.stageFolder,
              assetPath: _assetPath(),
            );
    }

    final double width = MediaQuery.of(context).size.width;

    final bool isDesktop = width >= 900;

    return Scaffold(
      backgroundColor: background,

      appBar: _buildAppBar(context, isDesktop),

      body: isLoading
          ? _buildLoadingScreen()
          : errorMessage.isNotEmpty
          ? _buildErrorScreen()
          : _buildPdfScreen(isDesktop),
    );
  }

  // ============================================================
  // APP BAR
  // ============================================================

  PreferredSizeWidget _buildAppBar(BuildContext context, bool isDesktop) {
    return AppBar(
      elevation: 0,

      scrolledUnderElevation: 0,

      backgroundColor: navy,

      toolbarHeight: isDesktop ? 68 : 62,

      leading: Padding(
        padding: const EdgeInsets.only(left: 10, top: 10, bottom: 10),

        child: Material(
          color: Colors.white.withValues(alpha: 0.12),

          borderRadius: BorderRadius.circular(13),

          child: InkWell(
            borderRadius: BorderRadius.circular(13),

            onTap: () {
              Navigator.pop(context);
            },

            child: const Icon(
              Icons.arrow_back_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
        ),
      ),

      titleSpacing: 14,

      title: Row(
        children: [
          // ======================================================
          // PDF ICON
          // ======================================================
          Container(
            width: 42,
            height: 42,

            decoration: BoxDecoration(
              color: teal,

              borderRadius: BorderRadius.circular(13),

              boxShadow: [
                BoxShadow(
                  color: teal.withValues(alpha: 0.25),

                  blurRadius: 14,

                  offset: const Offset(0, 5),
                ),
              ],
            ),

            child: const Icon(
              Icons.picture_as_pdf_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),

          const SizedBox(width: 12),

          // ======================================================
          // PDF TITLE
          // ======================================================
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,

              mainAxisAlignment: MainAxisAlignment.center,

              children: [
                Text(
                  widget.fileName,

                  maxLines: 1,

                  overflow: TextOverflow.ellipsis,

                  style: GoogleFonts.poppins(
                    color: Colors.white,

                    fontSize: isDesktop ? 15 : 13,

                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 1),

                Row(
                  children: [
                    Text(
                      _formatStage(widget.stageFolder),

                      style: GoogleFonts.poppins(
                        color: Colors.white.withValues(alpha: 0.72),

                        fontSize: 10,

                        fontWeight: FontWeight.w500,
                      ),
                    ),

                    if (totalPages > 0) ...[
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 7),

                        width: 4,
                        height: 4,

                        decoration: const BoxDecoration(
                          color: yellow,
                          shape: BoxShape.circle,
                        ),
                      ),

                      Text(
                        '$totalPages pages',

                        style: GoogleFonts.poppins(
                          color: Colors.white.withValues(alpha: 0.72),

                          fontSize: 10,

                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          // ======================================================
          // RELOAD BUTTON
          // ======================================================
          Material(
            color: Colors.white.withValues(alpha: 0.10),

            borderRadius: BorderRadius.circular(12),

            child: InkWell(
              borderRadius: BorderRadius.circular(12),

              onTap: isLoading ? null : _reloadPdf,

              child: const Padding(
                padding: EdgeInsets.all(10),

                child: Icon(
                  Icons.refresh_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
          ),

          const SizedBox(width: 10),
        ],
      ),
    );
  }

  // ============================================================
  // LOADING
  // ============================================================

  Widget _buildLoadingScreen() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,

          colors: [background, backgroundDark],
        ),
      ),

      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 390),

          margin: const EdgeInsets.all(24),

          padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 32),

          decoration: BoxDecoration(
            color: Colors.white,

            borderRadius: BorderRadius.circular(26),

            border: Border.all(color: navy.withValues(alpha: 0.10)),

            boxShadow: [
              BoxShadow(
                color: navy.withValues(alpha: 0.13),

                blurRadius: 35,

                offset: const Offset(0, 14),
              ),
            ],
          ),

          child: Column(
            mainAxisSize: MainAxisSize.min,

            children: [
              // ==================================================
              // LOGO STYLE ICON
              // ==================================================
              Container(
                width: 78,
                height: 78,

                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,

                    colors: [navy, blue],
                  ),

                  borderRadius: BorderRadius.circular(24),
                ),

                child: Stack(
                  alignment: Alignment.center,

                  children: [
                    const Icon(
                      Icons.menu_book_rounded,
                      color: Colors.white,
                      size: 34,
                    ),

                    Positioned(
                      bottom: 14,
                      right: 15,

                      child: Container(
                        width: 9,
                        height: 9,

                        decoration: const BoxDecoration(
                          color: yellow,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              Text(
                'Opening your material',

                style: GoogleFonts.poppins(
                  color: navy,

                  fontSize: 18,

                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 7),

              // 📥 real download progress (admin PDFs) — not a frozen bar
              Obx(() {
                final id = widget.lessonId ?? '';
                final p = id.isEmpty ? null : MaterialCache.progress[id];
                final size = id.isEmpty ? null : MaterialCache.sizeText[id];
                return Text(
                  p == null
                      ? 'Preparing your learning document...'
                      : p < 0
                          ? 'Downloading… ${size ?? ''}\nSaved on your phone after this.'
                          : 'Downloading ${(p * 100).toStringAsFixed(0)}%  •  ${size ?? ''}\nSaved on your phone after this.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(
                    color: navy.withValues(alpha: 0.58),
                    fontSize: 12,
                    height: 1.5,
                  ),
                );
              }),

              const SizedBox(height: 20),

              // ==================================================
              // BRAND LOADING BAR (moves with the download)
              // ==================================================
              Container(
                height: 5,
                width: 180,

                decoration: BoxDecoration(
                  color: periwinkle.withValues(alpha: 0.18),

                  borderRadius: BorderRadius.circular(10),
                ),

                child: Obx(() => FractionallySizedBox(
                  alignment: Alignment.centerLeft,

                  widthFactor: (() {
                    final p = MaterialCache.progress[widget.lessonId ?? ''];
                    return p == null || p < 0 ? 0.55 : p.clamp(0.05, 1.0).toDouble();
                  })(),

                  child: Container(
                    decoration: BoxDecoration(
                      color: teal,

                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                )),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // ERROR SCREEN
  // ============================================================

  Widget _buildErrorScreen() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,

          colors: [background, backgroundDark],
        ),
      ),

      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),

          child: Container(
            constraints: const BoxConstraints(maxWidth: 520),

            padding: const EdgeInsets.all(30),

            decoration: BoxDecoration(
              color: Colors.white,

              borderRadius: BorderRadius.circular(26),

              border: Border.all(color: errorRed.withValues(alpha: 0.15)),

              boxShadow: [
                BoxShadow(
                  color: navy.withValues(alpha: 0.13),

                  blurRadius: 35,

                  offset: const Offset(0, 14),
                ),
              ],
            ),

            child: Column(
              mainAxisSize: MainAxisSize.min,

              children: [
                Container(
                  width: 76,
                  height: 76,

                  decoration: BoxDecoration(
                    color: errorRed.withValues(alpha: 0.10),

                    borderRadius: BorderRadius.circular(23),
                  ),

                  child: const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: errorRed,
                    size: 34,
                  ),
                ),

                const SizedBox(height: 20),

                Text(
                  'Unable to open document',

                  textAlign: TextAlign.center,

                  style: GoogleFonts.poppins(
                    color: navy,

                    fontSize: 19,

                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 10),

                Text(
                  errorMessage,

                  textAlign: TextAlign.center,

                  style: GoogleFonts.poppins(
                    color: navy.withValues(alpha: 0.58),

                    fontSize: 11.5,

                    height: 1.55,
                  ),
                ),

                const SizedBox(height: 24),

                // =================================================
                // TRY AGAIN
                // =================================================
                SizedBox(
                  width: double.infinity,
                  height: 50,

                  child: ElevatedButton.icon(
                    onPressed: _reloadPdf,

                    icon: const Icon(Icons.refresh_rounded, size: 20),

                    label: Text(
                      'Try again',

                      style: GoogleFonts.poppins(
                        fontSize: 13,

                        fontWeight: FontWeight.w700,
                      ),
                    ),

                    style: ElevatedButton.styleFrom(
                      backgroundColor: teal,

                      foregroundColor: Colors.white,

                      elevation: 0,

                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // =================================================
                // GO BACK
                // =================================================
                SizedBox(
                  width: double.infinity,
                  height: 48,

                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.pop(context);
                    },

                    style: OutlinedButton.styleFrom(
                      foregroundColor: navy,

                      side: BorderSide(
                        color: navy.withValues(alpha: 0.18),

                        width: 1.2,
                      ),

                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),

                    child: Text(
                      'Go back',

                      style: GoogleFonts.poppins(
                        fontSize: 12.5,

                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // PDF SCREEN
  // ============================================================

  Widget _buildPdfScreen(bool isDesktop) {
    return Container(
      color: background,

      child: Stack(
        children: [
          // ======================================================
          // PDF PAPER (Filled cleanly without gap alignment issues)
          // ======================================================
          Positioned.fill(
            child: Container(
              margin: EdgeInsets.symmetric(
                horizontal: isDesktop ? 30 : 0,
                vertical: isDesktop ? 12 : 0,
              ),

              decoration: BoxDecoration(
                color: Colors.white,

                borderRadius: BorderRadius.circular(isDesktop ? 20 : 0),

                border: Border.all(color: navy.withValues(alpha: 0.12)),

                boxShadow: isDesktop
                    ? [
                        BoxShadow(
                          color: navy.withValues(alpha: 0.14),

                          blurRadius: 35,

                          offset: const Offset(0, 14),
                        ),
                      ]
                    : null,
              ),

              clipBehavior: Clip.antiAlias,

              child: PDFView(
                filePath: localPdfPath!,

                enableSwipe: true,

                swipeHorizontal: false,

                autoSpacing: true,

                pageFling: false, // smooth scroll (no jumping to the last page)

                pageSnap: false,

                defaultPage: 0,

                fitPolicy: FitPolicy.BOTH,

                onRender: (pages) {
                  if (!mounted) return;

                  setState(() {
                    totalPages = pages ?? 0;
                  });
                },

                onPageChanged: (page, total) {
                  if (!mounted) return;

                  setState(() {
                    currentPage = page ?? 0;

                    totalPages = total ?? totalPages;
                  });
                },

                onError: (error) {
                  debugPrint('PDF Render Error: $error');
                },

                onPageError: (page, error) {
                  debugPrint('PDF Page $page Error: $error');
                },
              ),
            ),
          ),

          // ======================================================
          // PAGE INDICATOR
          // ======================================================
          if (totalPages > 0)
            Positioned(
              bottom: isDesktop ? 24 : 18,

              left: 0,
              right: 0,

              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 17,
                      vertical: 9,
                    ),

                    decoration: BoxDecoration(
                      color: navy,

                      borderRadius: BorderRadius.circular(30),

                      boxShadow: [
                        BoxShadow(
                          color: navy.withValues(alpha: 0.25),

                          blurRadius: 18,

                          offset: const Offset(0, 7),
                        ),
                      ],
                    ),

                    child: Row(
                      mainAxisSize: MainAxisSize.min,

                      children: [
                        const Icon(
                          Icons.menu_book_rounded,

                          color: yellow,

                          size: 15,
                        ),

                        const SizedBox(width: 7),

                        Text(
                          'Page ${currentPage + 1} of $totalPages',

                          style: GoogleFonts.poppins(
                            color: Colors.white,

                            fontSize: 11,

                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // FORMAT STAGE NAME
  // ============================================================

  String _formatStage(String value) {
    // Clean up pathing values like "Hindi/stagehindiStage1" into clear friendly strings like "Hindi Stage 1"
    if (value.toLowerCase().contains('hindi')) {
      final regExp = RegExp(r'stage(\d+)', caseSensitive: false);
      final match = regExp.firstMatch(value);
      final stageNum = match != null ? match.group(1) : '1';
      return 'Hindi Stage $stageNum';
    }

    final String clean = value.replaceAll('_', ' ').replaceAll('-', ' ').trim();

    if (clean.isEmpty) {
      return 'Learning material';
    }

    return clean
        .split(' ')
        .map((word) {
          if (word.isEmpty) return word;

          return word[0].toUpperCase() + word.substring(1).toLowerCase();
        })
        .join(' ');
  }
}
