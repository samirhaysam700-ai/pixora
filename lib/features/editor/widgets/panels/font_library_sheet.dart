import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../providers/custom_fonts_provider.dart';
import '../../services/google_fonts_library_service.dart';
import '../layer_renderer.dart';

/// Opens the Canva-style Pro Font Library bottom sheet (1,900+ Google Fonts + Imported Fonts).
/// Any font tapped is automatically downloaded, saved permanently on the phone for 100% offline use,
/// and applied directly to the text layer via [onSelectFont].
Future<void> showCanvaFontLibrarySheet(
  BuildContext context, {
  required String currentFontFamily,
  required String previewText,
  required ValueChanged<String> onSelectFont,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final h = MediaQuery.of(ctx).size.height * 0.88;
      return Container(
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: _CanvaFontLibraryView(
          currentFontFamily: currentFontFamily,
          initialPreviewText: previewText,
          onSelectFont: onSelectFont,
        ),
      );
    },
  );
}

enum _FontLangTab { arabic, english, all, saved }

enum _FontSortMode { popular, trending, name }

class _CanvaFontLibraryView extends ConsumerStatefulWidget {
  final String currentFontFamily;
  final String initialPreviewText;
  final ValueChanged<String> onSelectFont;

  const _CanvaFontLibraryView({
    required this.currentFontFamily,
    required this.initialPreviewText,
    required this.onSelectFont,
  });

  @override
  ConsumerState<_CanvaFontLibraryView> createState() =>
      _CanvaFontLibraryViewState();
}

class _CanvaFontLibraryViewState extends ConsumerState<_CanvaFontLibraryView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _sampleCtrl = TextEditingController();

  List<GoogleFontEntry> _catalog = const [];
  bool _loadingCatalog = true;
  String? _catalogError;

  late _FontLangTab _tab;
  String _arabicStyle = 'all';
  String _englishCat = 'all';
  _FontSortMode _sort = _FontSortMode.popular;
  String _query = '';

  late String _selectedFamily;
  String? _downloadingFamily;
  bool _importingFont = false;
  bool _showSampleEditor = false;

  static const Map<String, String> _enCatLabelsAr = {
    'sans-serif': 'بدون زخرفة',
    'serif': 'بزخرفة',
    'display': 'عرض',
    'handwriting': 'يدوي',
    'monospace': 'ثابت العرض',
  };

  static const Map<String, String> _enCatLabelsEn = {
    'sans-serif': 'Sans Serif',
    'serif': 'Serif',
    'display': 'Display',
    'handwriting': 'Handwriting',
    'monospace': 'Monospace',
  };

  @override
  void initState() {
    super.initState();
    _selectedFamily = widget.currentFontFamily;
    final cleanPreview = widget.initialPreviewText.trim().replaceAll('\n', ' ');
    final hasArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(cleanPreview);
    _tab = hasArabic || cleanPreview.isEmpty
        ? _FontLangTab.arabic
        : _FontLangTab.english;
    _sampleCtrl.text = cleanPreview;
    _loadCatalog();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _sampleCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog({bool forceRefresh = false}) async {
    setState(() {
      _loadingCatalog = true;
      _catalogError = null;
    });
    try {
      final list = await GoogleFontsLibraryService.fetchCatalog(
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _catalog = list;
        _loadingCatalog = false;
      });
    } catch (e) {
      if (!mounted) return;
      // Graceful offline fallback: build catalog from built-in 96 fonts + downloaded fonts
      final fallback = <GoogleFontEntry>[];
      int pop = 1;
      for (final f in arabicFontCatalog) {
        fallback.add(
          GoogleFontEntry(
            family: f,
            category: 'sans-serif',
            isArabic: true,
            arabicStyle:
                GoogleFontsLibraryService.classifyArabicStyle(f) ?? 'أخرى',
            popularity: pop++,
            trending: pop,
          ),
        );
      }
      for (final f in latinFontCatalog) {
        fallback.add(
          GoogleFontEntry(
            family: f,
            category: 'sans-serif',
            isArabic: false,
            arabicStyle: null,
            popularity: pop++,
            trending: pop,
          ),
        );
      }
      setState(() {
        _catalog = fallback;
        _loadingCatalog = false;
        _catalogError = '$e';
      });
    }
  }

  Future<void> _importCustomFont(AppStrings s) async {
    if (_importingFont) return;
    setState(() => _importingFont = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
      );
      if (picked != null && picked.files.isNotEmpty) {
        final paths = picked.files
            .map((f) => f.path)
            .whereType<String>()
            .where((p) => p.isNotEmpty)
            .toList();
        final added =
            await ref.read(customFontsProvider.notifier).importFontFiles(paths);
        if (!mounted) return;
        if (added.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                s.isAr
                    ? 'يرجى اختيار ملف خط بصيغة .ttf أو .otf'
                    : 'Please pick a .ttf or .otf font file',
              ),
            ),
          );
        } else {
          final family = added.first.familyName;
          for (final item in added.reversed) {
            ref.read(recentUsedFontsProvider.notifier).recordUsed(item.familyName);
          }
          setState(() {
            _selectedFamily = family;
            _tab = _FontLangTab.saved;
          });
          widget.onSelectFont(family);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(
                s.isAr
                    ? 'تم استيراد ${added.length} خط وحفظه بدون إنترنت ✓'
                    : 'Imported ${added.length} font(s) offline ✓',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import font: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importingFont = false);
    }
  }

  Future<void> _applyGoogleFont(GoogleFontEntry entry, AppStrings s) async {
    if (_downloadingFamily != null) return;

    final alreadySaved =
        ref.read(downloadedGoogleFontsProvider).contains(entry.family);
    if (alreadySaved &&
        CustomFontsNotifier.loadedFamilies.contains(entry.family)) {
      ref.read(recentUsedFontsProvider.notifier).recordUsed(entry.family);
      setState(() => _selectedFamily = entry.family);
      widget.onSelectFont(entry.family);
      return;
    }

    setState(() => _downloadingFamily = entry.family);
    try {
      final ok = await ref
          .read(downloadedGoogleFontsProvider.notifier)
          .ensureDownloaded(entry.family);
      if (!mounted) return;
      ref.read(recentUsedFontsProvider.notifier).recordUsed(entry.family);
      setState(() {
        _downloadingFamily = null;
        _selectedFamily = entry.family;
      });
      widget.onSelectFont(entry.family);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            ok
                ? (s.isAr
                    ? 'تم تنزيل وحفظ «${entry.family}» للعمل بدون إنترنت ✓'
                    : 'Downloaded "${entry.family}" for offline use ✓')
                : (s.isAr
                    ? 'تم تطبيق الخط «${entry.family}»'
                    : 'Applied "${entry.family}"'),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _downloadingFamily = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تعذر تنزيل الخط، تأكد من الاتصال بالإنترنت'
                : 'Could not download font — check internet connection',
          ),
        ),
      );
    }
  }

  List<GoogleFontEntry> _filteredCatalog(Set<String> downloaded) {
    Iterable<GoogleFontEntry> list = _catalog;
    if (_tab == _FontLangTab.arabic) {
      list = list.where((f) => f.isArabic);
      if (_arabicStyle != 'all') {
        list = list.where((f) => (f.arabicStyle ?? 'أخرى') == _arabicStyle);
      }
    } else if (_tab == _FontLangTab.english) {
      list = list.where((f) => !f.isArabic);
      if (_englishCat != 'all') {
        list = list.where((f) => f.category == _englishCat);
      }
    } else if (_tab == _FontLangTab.saved) {
      final byName = {for (final f in _catalog) f.family: f};
      final savedEntries = <GoogleFontEntry>[];
      for (final fam in downloaded) {
        final found = byName[fam];
        if (found != null) {
          savedEntries.add(found);
        } else {
          final isAr = arabicFontCatalog.contains(fam);
          savedEntries.add(
            GoogleFontEntry(
              family: fam,
              category: 'sans-serif',
              isArabic: isAr,
              arabicStyle: isAr
                  ? (GoogleFontsLibraryService.classifyArabicStyle(fam) ??
                      'أخرى')
                  : null,
              popularity: 99999,
              trending: 99999,
            ),
          );
        }
      }
      list = savedEntries;
    }

    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where(
        (f) =>
            f.family.toLowerCase().contains(q) ||
            (f.arabicStyle?.toLowerCase().contains(q) ?? false) ||
            f.category.toLowerCase().contains(q),
      );
    }

    final out = list.toList();
    switch (_sort) {
      case _FontSortMode.name:
        out.sort((a, b) => a.family.compareTo(b.family));
      case _FontSortMode.trending:
        out.sort((a, b) => a.trending.compareTo(b.trending));
      case _FontSortMode.popular:
        out.sort((a, b) => a.popularity.compareTo(b.popularity));
    }
    return out;
  }

  String _previewSampleFor(bool isArabic, AppStrings s) {
    final userText = _sampleCtrl.text.trim();
    if (userText.isNotEmpty) {
      final hasAr = RegExp(r'[\u0600-\u06FF]').hasMatch(userText);
      if (isArabic && hasAr) return userText;
      if (!isArabic && !hasAr) return userText;
      if (isArabic && !hasAr) return '$userText • الخط العربي الجميل';
    }
    return isArabic
        ? 'الخط العربي الجميل يُضفي لمسة فنية'
        : 'Design with style & elegance';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final customFonts = ref.watch(customFontsProvider);
    final downloaded = ref.watch(downloadedGoogleFontsProvider);
    final recentFonts = ref.watch(recentUsedFontsProvider);

    final arCount = _catalog.where((f) => f.isArabic).length;
    final enCount = _catalog.length - arCount;
    final savedTotal = customFonts.length + downloaded.length;
    final filtered = _filteredCatalog(downloaded);
    final qLower = _query.trim().toLowerCase();
    final filteredCustom = customFonts
        .where((c) =>
            qLower.isEmpty ||
            c.displayName.toLowerCase().contains(qLower) ||
            c.familyName.toLowerCase().contains(qLower))
        .toList();

    return SafeArea(
      top: false,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.borderSubtle(isDark),
              borderRadius: BorderRadius.circular(99),
            ),
          ),

          // ---- HEADER ----
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.font_download_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.isAr ? 'مكتبة الخطوط' : 'Font Library',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                      Text(
                        _loadingCatalog
                            ? (s.isAr
                                ? 'جاري تحميل قائمة الخطوط...'
                                : 'Loading font catalog...')
                            : (s.isAr
                                ? '${_catalog.length} خط • أي خط تستخدمه يُحفظ بدون إنترنت'
                                : '${_catalog.length} fonts • Used fonts save offline'),
                        style: TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
                // Import custom TTF/OTF button
                GestureDetector(
                  onTap: _importingFont ? null : () => _importCustomFont(s),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_importingFont)
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: Colors.white,
                            ),
                          )
                        else
                          const Icon(Icons.upload_file_rounded,
                              size: 14, color: Colors.white),
                        const SizedBox(width: 4),
                        Text(
                          s.isAr ? 'استيراد' : 'Import',
                          style: const TextStyle(
                            fontSize: 11.2,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),

          // ---- MAIN LANGUAGE TABS (Canva Segmented Bar) ----
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.borderSubtle(isDark)),
              ),
              child: Row(
                children: [
                  _langTabPill(
                    s.isAr ? 'عربي ($arCount)' : 'Arabic ($arCount)',
                    _FontLangTab.arabic,
                    isDark,
                  ),
                  _langTabPill(
                    s.isAr ? 'إنجليزي ($enCount)' : 'English ($enCount)',
                    _FontLangTab.english,
                    isDark,
                  ),
                  _langTabPill(
                    s.isAr ? 'الكل' : 'All',
                    _FontLangTab.all,
                    isDark,
                  ),
                  _langTabPill(
                    s.isAr ? 'المحفوظة ($savedTotal)' : 'Saved ($savedTotal)',
                    _FontLangTab.saved,
                    isDark,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // ---- SEARCH + SORT + SAMPLE TOGGLE ROW ----
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: AppColors.borderSubtle(isDark)),
                    ),
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _query = v),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textPrimary(isDark),
                      ),
                      decoration: InputDecoration(
                        hintText: s.isAr
                            ? 'ابحث باسم الخط (مثل Cairo, Amiri)...'
                            : 'Search font family...',
                        hintStyle: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted(isDark),
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: AppColors.primaryViolet,
                        ),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 16),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _query = '');
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // Sort popup pill
                PopupMenuButton<_FontSortMode>(
                  initialValue: _sort,
                  onSelected: (v) {
                    setState(() => _sort = v);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _FontSortMode.popular,
                      child: Text(s.isAr ? 'الأكثر شعبية' : 'Most Popular'),
                    ),
                    PopupMenuItem(
                      value: _FontSortMode.trending,
                      child: Text(s.isAr ? 'الأكثر رواجًا' : 'Trending'),
                    ),
                    PopupMenuItem(
                      value: _FontSortMode.name,
                      child: Text(s.isAr ? 'أبجديًا (A-Z)' : 'Alphabetical'),
                    ),
                  ],
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: AppColors.borderSubtle(isDark)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.sort_rounded,
                          size: 16,
                          color: AppColors.primaryViolet,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _sort == _FontSortMode.popular
                              ? (s.isAr ? 'شعبية' : 'Popular')
                              : _sort == _FontSortMode.trending
                                  ? (s.isAr ? 'رواجًا' : 'Trend')
                                  : 'A-Z',
                          style: TextStyle(
                            fontSize: 11.2,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // Toggle live sample editor
                GestureDetector(
                  onTap: () {
                    setState(() => _showSampleEditor = !_showSampleEditor);
                  },
                  child: Container(
                    height: 40,
                    width: 40,
                    decoration: BoxDecoration(
                      color: _showSampleEditor
                          ? AppColors.primaryViolet
                          : AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: _showSampleEditor
                            ? AppColors.primaryViolet
                            : AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Icon(
                      Icons.edit_note_rounded,
                      size: 19,
                      color: _showSampleEditor
                          ? Colors.white
                          : AppColors.primaryViolet,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Optional Custom Preview Text Input
          if (_showSampleEditor) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.chipFill(isDark),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.primaryViolet.withValues(alpha: 0.4),
                  ),
                ),
                child: TextField(
                  controller: _sampleCtrl,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textPrimary(isDark),
                  ),
                  decoration: InputDecoration(
                    hintText: s.isAr
                        ? 'اكتب جملة لمعاينتها بكل الخطوط...'
                        : 'Type preview text for all fonts...',
                    hintStyle: TextStyle(
                      fontSize: 11.8,
                      color: AppColors.textMuted(isDark),
                    ),
                    prefixIcon: const Icon(
                      Icons.text_fields_rounded,
                      size: 16,
                      color: AppColors.primaryViolet,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                  ),
                ),
              ),
            ),
          ],

          // ---- ARABIC STYLE OR ENGLISH CATEGORY SUB-CHIPS ----
          if (_tab == _FontLangTab.arabic || _tab == _FontLangTab.english) ...[
            const SizedBox(height: 8),
            _buildCategoryChips(s, isDark),
          ],

          if (_catalogError != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Icon(Icons.wifi_off_rounded,
                      size: 13, color: Colors.orange),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      s.isAr
                          ? 'وضع عدم الاتصال — يتم عرض الخطوط المحلية والمحفوظة'
                          : 'Offline mode — showing built-in & saved fonts',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _loadCatalog(forceRefresh: true),
                    child: Text(
                      s.isAr ? 'تحديث' : 'Retry',
                      style: const TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryViolet,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 8),

          // ---- VIRTUALIZED FONT LIST ----
          Expanded(
            child: _loadingCatalog
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primaryViolet,
                    ),
                  )
                : _buildFontList(
                    filtered: filtered,
                    allCustomFonts: customFonts,
                    tabCustomFonts:
                        _tab == _FontLangTab.saved || _tab == _FontLangTab.all
                            ? filteredCustom
                            : const [],
                    recentFonts: recentFonts,
                    downloaded: downloaded,
                    s: s,
                    isDark: isDark,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _langTabPill(String label, _FontLangTab tab, bool isDark) {
    final active = _tab == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _tab = tab;
            _arabicStyle = 'all';
            _englishCat = 'all';
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            gradient: active ? AppColors.primaryGradient : null,
            borderRadius: BorderRadius.circular(11),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: active ? FontWeight.w800 : FontWeight.w700,
              color: active ? Colors.white : AppColors.textMuted(isDark),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryChips(AppStrings s, bool isDark) {
    final chips = <({String label, String value, int count})>[];
    if (_tab == _FontLangTab.arabic) {
      final arFonts = _catalog.where((f) => f.isArabic).toList();
      final counts = <String, int>{};
      for (final f in arFonts) {
        final st = f.arabicStyle ?? 'أخرى';
        counts[st] = (counts[st] ?? 0) + 1;
      }
      chips.add((label: s.isAr ? 'الكل' : 'All', value: 'all', count: arFonts.length));
      for (final st in GoogleFontsLibraryService.arabicStyleOrder) {
        final c = counts[st] ?? 0;
        if (c > 0) chips.add((label: st, value: st, count: c));
      }
    } else {
      final enFonts = _catalog.where((f) => !f.isArabic).toList();
      final counts = <String, int>{};
      for (final f in enFonts) {
        counts[f.category] = (counts[f.category] ?? 0) + 1;
      }
      chips.add((label: s.isAr ? 'الكل' : 'All', value: 'all', count: enFonts.length));
      for (final cat in GoogleFontsLibraryService.englishCategoryOrder) {
        final c = counts[cat] ?? 0;
        if (c > 0) {
          final lbl = s.isAr
              ? (_enCatLabelsAr[cat] ?? cat)
              : (_enCatLabelsEn[cat] ?? cat);
          chips.add((label: lbl, value: cat, count: c));
        }
      }
    }

    return SizedBox(
      height: 32,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final ch = chips[idx];
          final active = _tab == _FontLangTab.arabic
              ? _arabicStyle == ch.value
              : _englishCat == ch.value;
          return GestureDetector(
            onTap: () {
              setState(() {
                if (_tab == _FontLangTab.arabic) {
                  _arabicStyle = ch.value;
                } else {
                  _englishCat = ch.value;
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.28 : 0.14)
                    : AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: active
                      ? AppColors.primaryViolet
                      : AppColors.borderSubtle(isDark),
                ),
              ),
              child: Text(
                '${ch.label} (${ch.count})',
                style: TextStyle(
                  fontSize: 11.2,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active
                      ? AppColors.primaryViolet
                      : AppColors.textPrimary(isDark),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFontList({
    required List<GoogleFontEntry> filtered,
    required List<CustomFontAsset> allCustomFonts,
    required List<CustomFontAsset> tabCustomFonts,
    required List<String> recentFonts,
    required Set<String> downloaded,
    required AppStrings s,
    required bool isDark,
  }) {
    final qLower = _query.trim().toLowerCase();
    final hasSubFilter = (_tab == _FontLangTab.arabic && _arabicStyle != 'all') ||
        (_tab == _FontLangTab.english && _englishCat != 'all');

    final customByFamilyLower = <String, CustomFontAsset>{
      for (final cf in allCustomFonts) cf.familyName.toLowerCase(): cf,
    };
    final catalogByFamilyLower = <String, GoogleFontEntry>{
      for (final g in _catalog) g.family.toLowerCase(): g,
    };
    final filteredSetLower = <String>{
      for (final g in filtered) g.family.toLowerCase(),
    };

    // Unified display list:
    // 1) Recently used fonts ALWAYS first in exact MRU order (index 0 = last used font!)
    // 2) Remaining custom fonts for this tab (deduplicated)
    // 3) Remaining catalog fonts for this tab (deduplicated)
    final items = <({
      CustomFontAsset? custom,
      GoogleFontEntry? google,
      bool isRecent,
    })>[];
    final emittedFamiliesLower = <String>{};

    for (final rawFam in recentFonts) {
      final key = rawFam.trim().toLowerCase();
      if (key.isEmpty || emittedFamiliesLower.contains(key)) continue;

      final cf = customByFamilyLower[key];
      if (cf != null) {
        if (hasSubFilter) continue;
        final matchesQuery = qLower.isEmpty ||
            cf.displayName.toLowerCase().contains(qLower) ||
            cf.familyName.toLowerCase().contains(qLower);
        if (!matchesQuery) continue;
        emittedFamiliesLower.add(key);
        items.add((custom: cf, google: null, isRecent: true));
        continue;
      }

      GoogleFontEntry? gEntry = catalogByFamilyLower[key];
      if (gEntry == null &&
          (downloaded.any((d) => d.toLowerCase() == key) ||
              pixoraFontCatalog.any((p) => p.toLowerCase() == key))) {
        final isAr = arabicFontCatalog.any((a) => a.toLowerCase() == key);
        gEntry = GoogleFontEntry(
          family: rawFam.trim(),
          category: 'sans-serif',
          isArabic: isAr,
          arabicStyle: isAr
              ? (GoogleFontsLibraryService.classifyArabicStyle(rawFam.trim()) ??
                  'أخرى')
              : null,
          popularity: 1,
          trending: 1,
        );
      }
      if (gEntry == null) continue;

      // When a specific sub-style/category is chosen, only pin recent fonts matching that sub-filter;
      // otherwise ('all'), ALWAYS pin all recently used fonts at the very top of the list!
      if (hasSubFilter && !filteredSetLower.contains(key)) continue;
      if (qLower.isNotEmpty) {
        final matchesQuery = gEntry.family.toLowerCase().contains(qLower) ||
            (gEntry.arabicStyle?.toLowerCase().contains(qLower) ?? false) ||
            gEntry.category.toLowerCase().contains(qLower);
        if (!matchesQuery) continue;
      }

      emittedFamiliesLower.add(key);
      items.add((custom: null, google: gEntry, isRecent: true));
    }

    for (final cf in tabCustomFonts) {
      final key = cf.familyName.toLowerCase();
      if (emittedFamiliesLower.add(key)) {
        items.add((custom: cf, google: null, isRecent: false));
      }
    }

    for (final g in filtered) {
      final key = g.family.toLowerCase();
      if (emittedFamiliesLower.add(key)) {
        items.add((custom: null, google: g, isRecent: false));
      }
    }

    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _tab == _FontLangTab.saved
                    ? Icons.offline_pin_outlined
                    : Icons.font_download_off_outlined,
                size: 46,
                color: AppColors.textMuted(isDark),
              ),
              const SizedBox(height: 10),
              Text(
                _tab == _FontLangTab.saved
                    ? (s.isAr
                        ? 'مفيش خطوط محفوظة لسه — أي خط تستخدمه من المكتبة هيتحفظ تلقائياً هنا للعمل بدون إنترنت'
                        : 'No saved fonts yet — any font you use is automatically saved offline here')
                    : (s.isAr ? 'مفيش خطوط مطابقة للبحث' : 'No matching fonts'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted(isDark),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 26),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = items[idx];
        if (item.custom != null) {
          return _buildCustomFontCard(
            item.custom!,
            s,
            isDark,
            isRecent: item.isRecent,
            isMostRecent: item.isRecent && idx == 0,
          );
        }
        final entry = item.google!;
        return _buildGoogleFontCard(
          entry,
          isSavedOffline: downloaded.contains(entry.family),
          isRecent: item.isRecent,
          isMostRecent: item.isRecent && idx == 0,
          s: s,
          isDark: isDark,
        );
      },
    );
  }

  Widget _buildCustomFontCard(
    CustomFontAsset cf,
    AppStrings s,
    bool isDark, {
    bool isRecent = false,
    bool isMostRecent = false,
  }) {
    final active = _selectedFamily == cf.familyName;
    final sample = _sampleCtrl.text.trim().isNotEmpty
        ? _sampleCtrl.text.trim()
        : (s.isAr ? 'خطك المستورد • ${cf.displayName}' : cf.displayName);
    return GestureDetector(
      onTap: () async {
        if (cf.isCloudPending) {
          final ok =
              await ref.read(customFontsProvider.notifier).ensureFontLoaded(cf);
          if (!ok || !mounted) return;
        }
        ref.read(recentUsedFontsProvider.notifier).recordUsed(cf.familyName);
        if (mounted) {
          setState(() => _selectedFamily = cf.familyName);
        }
        widget.onSelectFont(cf.familyName);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.18 : 0.08)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
            width: active ? 1.6 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    cf.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: active
                          ? AppColors.primaryViolet
                          : AppColors.textMuted(isDark),
                    ),
                  ),
                ),
                if (isRecent) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.primaryViolet.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          size: 11,
                          color: AppColors.primaryViolet,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          isMostRecent
                              ? (s.isAr ? 'آخر استخدام' : 'Last used')
                              : (s.isAr ? 'مستخدم' : 'Recent'),
                          style: const TextStyle(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryViolet,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 5),
                ],
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (cf.isCloudPending
                            ? const Color(0xFF0EA5E9)
                            : const Color(0xFF10B981))
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    cf.isCloudPending
                        ? (s.isAr ? 'سحابي ☁️' : 'Cloud ☁️')
                        : (s.isAr ? 'خطي • بدون نت' : 'Imported'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: cf.isCloudPending
                          ? const Color(0xFF0EA5E9)
                          : const Color(0xFF10B981),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () {
                    ref
                        .read(recentUsedFontsProvider.notifier)
                        .removeFont(cf.familyName);
                    ref.read(customFontsProvider.notifier).removeFont(cf.id);
                  },
                  child: Icon(
                    Icons.delete_outline_rounded,
                    size: 17,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              sample,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: resolvePixoraFont(
                cf.familyName,
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGoogleFontCard(
    GoogleFontEntry entry, {
    required bool isSavedOffline,
    bool isRecent = false,
    bool isMostRecent = false,
    required AppStrings s,
    required bool isDark,
  }) {
    final active = _selectedFamily == entry.family;
    final downloading = _downloadingFamily == entry.family;
    final sample = _previewSampleFor(entry.isArabic, s);
    final styleTag = entry.isArabic
        ? (entry.arabicStyle ?? 'أخرى')
        : (s.isAr
            ? (_enCatLabelsAr[entry.category] ?? entry.category)
            : (_enCatLabelsEn[entry.category] ?? entry.category));

    return GestureDetector(
      onTap: () => _applyGoogleFont(entry, s),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.18 : 0.08)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
            width: active ? 1.6 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.family,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.2,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? AppColors.primaryViolet
                                : AppColors.textMuted(isDark),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: entry.isArabic
                              ? AppColors.primaryViolet.withValues(alpha: 0.14)
                              : AppColors.borderSubtle(isDark)
                                  .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          styleTag,
                          style: TextStyle(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w700,
                            color: entry.isArabic
                                ? AppColors.primaryViolet
                                : AppColors.textMuted(isDark),
                          ),
                        ),
                      ),
                      if (isRecent) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.history_rounded,
                                size: 10.5,
                                color: Color(0xFF10B981),
                              ),
                              const SizedBox(width: 2.5),
                              Text(
                                isMostRecent
                                    ? (s.isAr ? 'آخر استخدام' : 'Last used')
                                    : (s.isAr ? 'مستخدم' : 'Recent'),
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (downloading)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.primaryViolet,
                    ),
                  )
                else if (active)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_rounded,
                            size: 13, color: Colors.white),
                        const SizedBox(width: 3),
                        Text(
                          s.isAr ? 'مُطبق' : 'Active',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (isSavedOffline)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.offline_pin_rounded,
                        size: 16,
                        color: Color(0xFF10B981),
                      ),
                      if (_tab == _FontLangTab.saved) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () {
                            ref
                                .read(recentUsedFontsProvider.notifier)
                                .removeFont(entry.family);
                            ref
                                .read(downloadedGoogleFontsProvider.notifier)
                                .remove(entry.family);
                          },
                          child: Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ],
                    ],
                  )
                else
                  Icon(
                    Icons.download_for_offline_outlined,
                    size: 18,
                    color: AppColors.textMuted(isDark),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              sample,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection:
                  entry.isArabic ? TextDirection.rtl : TextDirection.ltr,
              style: resolvePixoraFont(
                entry.family,
                fontSize: entry.isArabic ? 19.5 : 17.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
