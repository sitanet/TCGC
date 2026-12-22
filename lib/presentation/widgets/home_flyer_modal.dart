import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/utils/image_cache_manager.dart';

class HomeFlyerSlide {
  final int id;
  final String title;
  final String caption;
  final String imageUrl;
  final String actionUrl;
  final int sortOrder;

  const HomeFlyerSlide({
    required this.id,
    required this.title,
    required this.caption,
    required this.imageUrl,
    required this.actionUrl,
    required this.sortOrder,
  });

  factory HomeFlyerSlide.fromJson(Map<String, dynamic> json) {
    return HomeFlyerSlide(
      id: (json['id'] as num?)?.toInt() ?? 0,
      title: (json['title'] ?? '').toString().trim(),
      caption: (json['caption'] ?? '').toString().trim(),
      imageUrl: (json['image_url'] ?? '').toString().trim(),
      actionUrl: (json['action_url'] ?? '').toString().trim(),
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
    );
  }
}

class HomeFlyerModal extends StatefulWidget {
  final List<HomeFlyerSlide> slides;

  const HomeFlyerModal({
    super.key,
    required this.slides,
  });

  static Future<void> show(
    BuildContext context,
    List<HomeFlyerSlide> slides,
  ) {
    if (slides.isEmpty) return Future.value();
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Home Flyer Modal',
      barrierColor: Colors.black.withOpacity(0.76),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return HomeFlyerModal(slides: slides);
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<HomeFlyerModal> createState() => _HomeFlyerModalState();
}

class _HomeFlyerModalState extends State<HomeFlyerModal> {
  static const Color _gold = Color(0xFFD4AF37);
  static const Color _goldLight = Color(0xFFF3D479);
  static const Color _cardBg = Color(0xFF14141A);

  late final PageController _pageController;
  int _currentIndex = 0;
  Timer? _autoSlideTimer;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _startAutoSlide();
  }

  void _startAutoSlide() {
    _autoSlideTimer?.cancel();
    if (widget.slides.length <= 1) return;
    _autoSlideTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_pageController.hasClients) return;
      final next = (_currentIndex + 1) % widget.slides.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  void _goToPage(int index) {
    if (!_pageController.hasClients) return;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeInOutCubic,
    );
    _startAutoSlide();
  }

  Future<void> _openActionUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  void dispose() {
    _autoSlideTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final maxWidth = (size.width * 0.90).clamp(280.0, 430.0);
    final maxImageHeight = (size.height * 0.56).clamp(260.0, 480.0);
    final currentSlide = widget.slides[_currentIndex];
    final hasText =
        currentSlide.title.isNotEmpty || currentSlide.caption.isNotEmpty;
    final hasAction = currentSlide.actionUrl.isNotEmpty;
    final hasFooter = hasText || hasAction || widget.slides.length > 1;

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: maxWidth,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: _gold.withOpacity(0.45),
              width: 1.3,
            ),
            boxShadow: [
              BoxShadow(
                color: _gold.withOpacity(0.18),
                blurRadius: 30,
                spreadRadius: 1,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: Colors.black.withOpacity(0.65),
                blurRadius: 24,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Image carousel area
                SizedBox(
                  height: maxImageHeight,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: _pageController,
                        physics: const BouncingScrollPhysics(),
                        itemCount: widget.slides.length,
                        onPageChanged: (index) {
                          if (!mounted) return;
                          setState(() => _currentIndex = index);
                          _startAutoSlide();
                        },
                        itemBuilder: (context, index) {
                          final slide = widget.slides[index];
                          return GestureDetector(
                            onTap: slide.actionUrl.isNotEmpty
                                ? () => _openActionUrl(slide.actionUrl)
                                : null,
                            child: Container(
                              color: const Color(0xFF0C0C10),
                              child: CachedNetworkImage(
                                imageUrl: slide.imageUrl,
                                cacheManager: CustomImageCacheManager.instance,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity,
                                memCacheWidth: 900,
                                maxWidthDiskCache: 900,
                                placeholder: (context, url) => const Center(
                                  child: SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: _gold,
                                    ),
                                  ),
                                ),
                                errorWidget: (context, url, error) => Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.image_not_supported_outlined,
                                        color: Colors.white.withOpacity(0.45),
                                        size: 40,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Image unavailable',
                                        style: TextStyle(
                                          color: Colors.white.withOpacity(0.55),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      // Subtle bottom gradient scrim blending into footer
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 64,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  _cardBg.withOpacity(0.85),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Slide counter badge (top-left) when multiple slides
                      if (widget.slides.length > 1)
                        Positioned(
                          top: 12,
                          left: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.62),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: _gold.withOpacity(0.45),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              '${_currentIndex + 1} / ${widget.slides.length}',
                              style: const TextStyle(
                                color: _goldLight,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),

                      // Close button (top-right)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: Material(
                          color: Colors.black.withOpacity(0.62),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => Navigator.of(context).pop(),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.24),
                                  width: 1,
                                ),
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 19,
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Left / Right quick-tap arrows when multiple slides
                      if (widget.slides.length > 1) ...[
                        Positioned(
                          left: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _SlideNavArrow(
                              icon: Icons.chevron_left_rounded,
                              onTap: () => _goToPage(
                                (_currentIndex - 1 + widget.slides.length) %
                                    widget.slides.length,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _SlideNavArrow(
                              icon: Icons.chevron_right_rounded,
                              onTap: () => _goToPage(
                                (_currentIndex + 1) % widget.slides.length,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Footer: Title, caption, action CTA, and dot indicators
                if (hasFooter)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          _cardBg,
                          Color(0xFF1A1822),
                        ],
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (currentSlide.title.isNotEmpty) ...[
                          Text(
                            currentSlide.title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 5),
                        ],
                        if (currentSlide.caption.isNotEmpty) ...[
                          Text(
                            currentSlide.caption,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.78),
                              fontSize: 13,
                              height: 1.38,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (hasAction) ...[
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () =>
                                  _openActionUrl(currentSlide.actionUrl),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                                color: Color(0xFF141218),
                              ),
                              label: const Text(
                                'Learn More',
                                style: TextStyle(
                                  color: Color(0xFF141218),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _gold,
                                foregroundColor: const Color(0xFF141218),
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 11,
                                  horizontal: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                          if (widget.slides.length > 1)
                            const SizedBox(height: 12),
                        ],
                        if (widget.slides.length > 1)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(widget.slides.length, (i) {
                              final isActive = i == _currentIndex;
                              return GestureDetector(
                                onTap: () => _goToPage(i),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 240),
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3.5),
                                  height: 7,
                                  width: isActive ? 22 : 7,
                                  decoration: BoxDecoration(
                                    color: isActive
                                        ? _gold
                                        : Colors.white.withOpacity(0.32),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              );
                            }),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SlideNavArrow extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _SlideNavArrow({
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withOpacity(0.45),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withOpacity(0.20),
              width: 1,
            ),
          ),
          child: Icon(
            icon,
            color: Colors.white,
            size: 22,
          ),
        ),
      ),
    );
  }
}
