// lib/core/responsive.dart
//
// Uygulama mobilde tam ekran genişliğinde tasarlandı; web/masaüstünde geniş
// pencerede içeriğin uçtan uca gerilmesini önlemek için tek bir merkezi
// kural: içerik geniş ekranlarda ortalanır ve okunabilir bir genişlikte
// kalır, mobilde etkisi yoktur.

import 'package:flutter/material.dart';

class Responsive {
  Responsive._();

  /// 900px üzeri "geniş ekran" (web/masaüstü) sayılır — Kategori Özeti gibi
  /// grid'lerin sütun sayısını artırmak için kullanılır.
  static bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

  /// 600px üzeri "orta genişlik" (tablet/küçük masaüstü penceresi).
  static bool isMedium(BuildContext context) => MediaQuery.sizeOf(context).width >= 600;

  /// Geniş ekranlarda Kategori Özeti gibi grid'ler için sütun sayısı.
  static int gridColumns(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w >= 1200) return 4;
    if (w >= 900) return 3;
    return 2;
  }
}

/// İçeriği geniş ekranlarda (web/masaüstü) ortalar ve okunabilir bir
/// genişlikte tutar; mobilde (dar ekran) HİÇBİR görsel fark yaratmaz —
/// [maxWidth] zaten ekran genişliğinden büyükse ConstrainedBox etkisizdir.
class ResponsiveCenter extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const ResponsiveCenter({super.key, required this.child, this.maxWidth = 720});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
