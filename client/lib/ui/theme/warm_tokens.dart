import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract class Warm {
  static const Color ground = Color(0xFFF6F3EE);
  static const Color groundLift = Color(0xFFFDFCFA);
  static const Color groundLift0 = Color(0x00FDFCFA);

  static const Color stoneTop = Color(0xFFFFFEFC);
  static const Color stoneBottom = Color(0xFFF4F0E9);

  static const Color ink = Color(0xFF1C1917);
  static const Color inkSoft = Color(0x801C1917);
  static const Color inkFaint = Color(0x421C1917);
  static const Color inkGhost = Color(0x211C1917);

  static const Color _sh = Color(0xFF201810);
  static Color shadow(double opacity) => _sh.withValues(alpha: opacity);

  static const Color stoneTopPressed = Color(0xFFF6F3ED);
  static const Color stoneBottomPressed = Color(0xFFE8E3DA);

  static const Color warn = Color(0xFF8C5A4A);

  static const Color paper = Color(0xFFFDFAF4);
  static const Color wellEmpty = Color(0xFFECE6DC);
  static const Color wellBlankTop = Color(0xFFF8F3EA);
  static const Color wellBlankBottom = Color(0xFFEFE9DD);

  static const Color orbBlush = Color(0xFFF4C7BF);
  static const Color orbPeach = Color(0xFFF6D2AB);
  static const Color orbGold = Color(0xFFF0DFA9);
  static const Color orbSage = Color(0xFFCFE0C6);
  static const Color orbPeri = Color(0xFFC6D4EC);
  static const Color orbClay = Color(0xFFE9CDBE);

  static const List<Color> orbPalette = [
    orbBlush,
    orbPeach,
    orbGold,
    orbSage,
    orbPeri,
    orbClay,
  ];

  // Soil brown, shared by every primary button and the wordmark
  static const Color cta = Color(0xFF3B281E);
  static const Color ctaPressed = Color(0xFF2E1F17);
  static const Color ctaInk = Color(0xFFFAF1E7);
  // For marks that echo the buttons
  static const Color cocoa = cta;
  static const Color cocoaSoft = Color(0x803B281E);

  static ThemeData get theme => ThemeData(
        brightness: Brightness.light,
        useMaterial3: true,
        fontFamily: fontFamily,
        scaffoldBackgroundColor: ground,
        colorScheme: const ColorScheme.light(
          primary: cta,
          onPrimary: ctaInk,
          secondary: warn,
          surface: ground,
          onSurface: ink,
          error: warn,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: ground,
          foregroundColor: ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          systemOverlayStyle: overlayOnGround,
        ),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        // Every MaterialPageRoute goes back the platform's way: the edge
        // swipe on iOS, the predictive back gesture on Android
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        }),
      );

  // Form
  static const double ctaHeight = 56;
  static const double ctaRadius = 28;
  static const double fieldHeight = 58;
  static const double fieldRadius = 14;
  static const double otpCellWidth = 44;
  static const double otpCellHeight = 56;
  static const double otpCellRadius = 14;

  // Pushed pages pin their back button here; sticky labels sit right below
  static const double pageBarHeight = 60;
  // Nearly solid so the bar reads without a blur, which old phones pay for
  static const Color barGround = Color(0xF5F6F3EE);

  // Spacing
  static const double pagePad = 40;
  static const double headingToLead = 22;
  static const double leadMaxWidth = 304;
  static const double ctaBottomInset = 0.08;
  static const double dotsGap = 8;

  static const LinearGradient stoneFill = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [stoneTop, stoneBottom],
  );

  // Tinted with the button's own soil so it sits warmly on the cream
  static const List<BoxShadow> ctaShadow = [
    BoxShadow(color: Color(0x2E3B281E), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x243B281E), blurRadius: 12, offset: Offset(0, 4)),
  ];

  static const List<BoxShadow> ctaShadowIdle = [
    BoxShadow(color: Color(0x1A3B281E), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x143B281E), blurRadius: 8, offset: Offset(0, 3)),
  ];

  static List<BoxShadow> get stoneShadow => [
        BoxShadow(
            color: shadow(0.04), blurRadius: 2, offset: const Offset(0, 1)),
      ];

  static List<BoxShadow> get printShadow => [
        BoxShadow(
            color: shadow(0.05), blurRadius: 1.5, offset: const Offset(0, 1)),
        BoxShadow(
            color: shadow(0.05), blurRadius: 6, offset: const Offset(0, 3)),
        BoxShadow(
            color: shadow(0.055), blurRadius: 16, offset: const Offset(0, 8)),
        BoxShadow(
            color: shadow(0.06), blurRadius: 36, offset: const Offset(0, 18)),
        BoxShadow(
            color: shadow(0.07), blurRadius: 64, offset: const Offset(0, 34)),
      ];

  static List<BoxShadow> get printShadowBack => [
        BoxShadow(
            color: shadow(0.05), blurRadius: 2, offset: const Offset(0, 1)),
        BoxShadow(
            color: shadow(0.05), blurRadius: 14, offset: const Offset(0, 6)),
        BoxShadow(
            color: shadow(0.05), blurRadius: 30, offset: const Offset(0, 16)),
      ];

  static List<BoxShadow> get printShadowSmall => [
        BoxShadow(
            color: shadow(0.05), blurRadius: 1.5, offset: const Offset(0, 1)),
        BoxShadow(
            color: shadow(0.05), blurRadius: 7, offset: const Offset(0, 3)),
        BoxShadow(
            color: shadow(0.06), blurRadius: 18, offset: const Offset(0, 9)),
        BoxShadow(
            color: shadow(0.06), blurRadius: 34, offset: const Offset(0, 18)),
      ];

  static List<BoxShadow> get avatarShadow => [
        BoxShadow(
            color: shadow(0.07), blurRadius: 2, offset: const Offset(0, 1)),
        BoxShadow(
            color: shadow(0.06), blurRadius: 10, offset: const Offset(0, 4)),
      ];

  static List<BoxShadow> get sheetShadow => [
        BoxShadow(
            color: shadow(0.06), blurRadius: 6, offset: const Offset(2, 0)),
        BoxShadow(
            color: shadow(0.10), blurRadius: 44, offset: const Offset(18, 0)),
      ];

  static const LinearGradient recessFill = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFFFFEFC), Color(0xFFF4F0E9)],
  );

  static const LinearGradient blankWellFill = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [wellBlankTop, wellBlankBottom],
  );

  // Typography
  // Preserve exact reference weights through the variable font axis
  static const String fontFamily = 'Inter';

  static TextStyle _t(
    double size,
    int weight, {
    double? letterSpacing,
    double? height,
    Color color = ink,
    List<FontFeature>? features,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        fontWeight: FontWeight.values[(weight ~/ 100).clamp(1, 9) - 1],
        fontVariations: [FontVariation('wght', weight.toDouble())],
        letterSpacing: letterSpacing,
        height: height,
        color: color,
        fontFeatures: features,
      );

  // Shelf
  static TextStyle get h1 => _t(29, 600, letterSpacing: -0.87, height: 1.1);
  static TextStyle get sub =>
      _t(13.5, 400, letterSpacing: -0.027, color: inkSoft);
  static TextStyle get cardTitle => _t(17, 600, letterSpacing: -0.204);
  static TextStyle get cardTitleSmall => _t(12.5, 600, letterSpacing: -0.075);
  static TextStyle get meta => _t(12.5, 450, color: inkSoft);
  static TextStyle get metaNew => _t(12.5, 620, color: warn);
  static TextStyle get faceInitial => _t(10, 640, color: Color(0x9E1C1917));
  static TextStyle get faceMore => _t(11, 560, color: inkFaint);
  static TextStyle get avatarInitial => _t(14, 600, color: inkSoft);

  // Album day sections
  static TextStyle get albumDay => _t(13.5, 600, letterSpacing: -0.15);
  static TextStyle get albumDayCount => _t(12, 500,
      color: inkFaint, features: const [FontFeature.tabularFigures()]);

  // Shelf view picker
  static TextStyle get viewSaid => _t(12.5, 560, color: inkFaint);

  // Floating panels
  static const Color panel = Color(0xFFFDFAF5);
  static const Color axMuted = Color(0xFF736960);
  static const Color axLine = Color(0xFFE6DFD5);
  static const Color axDanger = Color(0xFFA43C2B);
  static TextStyle get axBase => _t(14, 450, letterSpacing: -0.18);
  static TextStyle get axTitle =>
      _t(23, 610, letterSpacing: -0.75, height: 1.18);
  static TextStyle get axBody =>
      _t(13.5, 430, letterSpacing: -0.08, height: 1.45, color: axMuted);
  static TextStyle get axButton => _t(15, 550, letterSpacing: -0.2);
  static TextStyle get axRowTitle => _t(15.5, 570, letterSpacing: -0.33);
  static TextStyle get axRowNote =>
      _t(12.7, 430, letterSpacing: -0.08, height: 1.45, color: axMuted);
  static TextStyle get axInviter => _t(13.5, 500,
      letterSpacing: -0.08, height: 1.45, color: const Color(0xFF64584E));
  static TextStyle get axLink => _t(13.5, 550, letterSpacing: -0.2);

  // Person panel and security code
  static const Color axWash = Color(0xFFF1EBE2);
  static TextStyle get axCopy =>
      _t(14, 430, letterSpacing: -0.08, height: 1.5, color: axMuted);
  static TextStyle get axH3 => _t(17, 590, letterSpacing: -0.5);
  static TextStyle get axDigits => _t(23, 530,
      letterSpacing: 2,
      color: const Color(0xFF594B40),
      features: const [FontFeature.tabularFigures()]);
  static TextStyle get axSmall => _t(13, 550, letterSpacing: -0.2);
  static TextStyle get axAdmin => _t(15, 550, letterSpacing: -0.2);
  static TextStyle get axChoice => _t(15, 570, letterSpacing: -0.2);
  static TextStyle get axReason => _t(14, 500, letterSpacing: -0.2);
  static TextStyle get axField => _t(14, 450, letterSpacing: -0.18);
  static TextStyle get axNote =>
      _t(13, 430, height: 1.4, color: const Color(0xFF66574B));

  // Profile photo framing, light on the photo's own dark blur
  static TextStyle get avNav =>
      _t(15, 500, letterSpacing: -0.25, color: const Color(0xFFFFFAF4));
  static TextStyle get avInstruction =>
      _t(13, 450, letterSpacing: -0.25, color: const Color(0xFFFFFAF4));
  static TextStyle get avUse => _t(16, 570, letterSpacing: -0.2, color: cta);
  static TextStyle get avNote =>
      _t(12.5, 430, letterSpacing: -0.1, color: const Color(0xD4FFF7EF));
  static TextStyle get avSheetTitle => _t(21, 600, letterSpacing: -0.65);
  static TextStyle get avRow => _t(14, 500, letterSpacing: -0.25);
  static TextStyle get avCaption => _t(15, 590, letterSpacing: -0.25);
  static TextStyle get avLibrary =>
      _t(13, 500, letterSpacing: -0.25, color: const Color(0xFF69594B));
  static TextStyle get avConfirm => _t(21, 600, letterSpacing: -0.5);

  // Debug log
  static TextStyle get logTitle => _t(30, 620, letterSpacing: -0.95);
  static TextStyle get logLead =>
      _t(13.5, 400, height: 1.45, color: const Color(0xFF736960));
  static TextStyle get logDay => _t(13, 560, color: const Color(0xFF736960));
  static TextStyle get logHead =>
      _t(15, 550, letterSpacing: -0.32, height: 1.28);
  static TextStyle get logCause =>
      _t(13.5, 400, color: const Color(0xFF6A5D52));
  static TextStyle get logWhen => _t(12.5, 400,
      color: const Color(0xFF736960),
      features: const [FontFeature.tabularFigures()]);
  static TextStyle get logPage => _t(13.5, 530, letterSpacing: -0.2);

  // When you leave and Blocked
  static const Color prefsMuted = Color(0xFF73695F);
  static const Color prefsRule = Color(0xFFDED8D0);
  static TextStyle get prefsTitle => _t(30, 620, letterSpacing: -0.94);
  static TextStyle get prefsLead =>
      _t(14.5, 400, letterSpacing: -0.18, height: 1.48, color: prefsMuted);
  static TextStyle get prefsMore => _t(14.5, 530, letterSpacing: -0.2);
  static TextStyle get prefsH2 => _t(18, 600, letterSpacing: -0.5);
  static TextStyle get prefsChoice => _t(14, 540, letterSpacing: -0.2);
  static TextStyle get prefsYou => _t(11, 600);
  static TextStyle get prefsCount =>
      _t(13, 540, letterSpacing: -0.1, color: prefsMuted);
  static TextStyle get prefsName => _t(15.5, 570, letterSpacing: -0.3);
  static TextStyle get prefsSince => _t(12.5, 400, color: prefsMuted);
  static TextStyle get prefsUnblock =>
      _t(13.5, 540, letterSpacing: -0.18, color: cta);
  static TextStyle get prefsBadge =>
      _t(17, 580, color: const Color(0xFF764D37));

  // Album empty
  static TextStyle get firstPhotoTitle => _t(24, 610, letterSpacing: -0.95);
  static TextStyle get firstPhotoNote =>
      _t(14, 400, letterSpacing: -0.25, height: 1.45, color: axMuted);
  static TextStyle get firstPhotoLimit =>
      _t(12.5, 400, letterSpacing: -0.15, height: 1.4, color: axMuted);
  static TextStyle get firstPhotoButton =>
      _t(15, 600, letterSpacing: 0.03, color: ctaInk);
  static TextStyle get firstPhotoInvite =>
      _t(14, 540, letterSpacing: -0.25, color: axMuted);
  static TextStyle get filterEmpty => _t(16, 500, color: inkSoft);

  // People page
  static TextStyle get ppSub => _t(13, 460, color: const Color(0xFF70675E));
  static TextStyle get ppOwner =>
      _t(10, 600, letterSpacing: 0.3, color: const Color(0xFF665242));
  static TextStyle get ppFilterNote =>
      _t(13, 400, color: const Color(0xFF746B63));
  static TextStyle get ppInvite => _t(14, 540, color: ctaInk);
  static TextStyle get countFilter =>
      _t(14, 540, letterSpacing: -0.25, color: const Color(0xFF695E55));
  static TextStyle get countFilterOn =>
      _t(14, 600, letterSpacing: -0.25, color: ink);
  static TextStyle get countFilterCount => _t(13, 500,
      color: const Color(0xFF74685D),
      features: const [FontFeature.tabularFigures()]);

  // Shelf dock
  static const Color dockStoneBottom = Color(0xFFFDFBF8);
  static const Color dockChevron = Color(0xFF817971);
  static const Color dockActivity = Color(0xFF534C48);
  static const Color dockCopy = Color(0xFFF5F1EB);
  static const Color dockLegendSoft = Color(0xFF73685F);
  static TextStyle get dockLabel => _t(10.5, 600);
  static TextStyle get dockMarkLabel => _t(10, 600);
  static TextStyle get dockName => _t(15, 620, letterSpacing: -0.2);
  static TextStyle get dockSmall =>
      _t(12, 485, letterSpacing: -0.2, color: dockLegendSoft);
  static TextStyle get dockId => _t(15, 620,
      letterSpacing: 0.5, features: const [FontFeature.tabularFigures()]);
  static TextStyle get dockChoice => _t(14, 585, letterSpacing: -0.27);

  // Activity timeline
  static const Color acMutedInk = Color(0xFF776F67);
  static const LinearGradient acGround = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFFDFBF7), ground],
    stops: [0, 0.44],
  );
  static TextStyle get acTitle =>
      _t(30, 610, letterSpacing: -1.05, height: 1.1);
  static TextStyle get acExplain => _t(14, 400, height: 1.4, color: acMutedInk);
  static TextStyle get acSwitch =>
      _t(13, 520, letterSpacing: -0.13, color: const Color(0xFF65594F));
  static TextStyle get acDay =>
      _t(13, 540, letterSpacing: -0.13, color: acMutedInk);
  static TextStyle get acSecurityDay =>
      _t(13, 580, letterSpacing: -0.1, color: const Color(0xFF81786E));
  static TextStyle get acAlbum =>
      _t(16, 590, letterSpacing: -0.38, height: 1.3);
  static TextStyle get acSaid =>
      _t(13, 400, letterSpacing: -0.12, height: 1.4, color: acMutedInk);
  static TextStyle get acLine =>
      _t(14.5, 430, letterSpacing: -0.2, height: 1.38);
  static TextStyle get acLead =>
      _t(14.5, 620, letterSpacing: -0.2, height: 1.38);
  static TextStyle get acMuted =>
      _t(13, 400, letterSpacing: -0.1, height: 1.4, color: acMutedInk);
  static TextStyle get acReview => _t(13, 580, color: cta);
  static TextStyle get acPill =>
      _t(12.5, 590, height: 1.35, color: const Color(0xFF4C3828));
  static TextStyle get acAlarmWho =>
      _t(14.5, 630, letterSpacing: -0.29, color: const Color(0xFF693F2E));
  static TextStyle get acAlarmWhere => _t(12, 400,
      letterSpacing: -0.07, height: 1.45, color: const Color(0xFF796050));
  static TextStyle get acAlarmBody => _t(13, 400,
      letterSpacing: -0.07, height: 1.45, color: const Color(0xFF5C493D));
  static TextStyle get acAction => _t(13, 590, color: ctaInk);
  static TextStyle get acFace => _t(12.5, 640, color: const Color(0xA81C1917));
  static TextStyle get acMore => _t(13, 620,
      letterSpacing: -0.2,
      color: const Color(0xFFFFFFFF),
      features: const [FontFeature.tabularFigures()]);
  static TextStyle get acBtnQuiet => _t(13.5, 560, color: inkSoft);
  static TextStyle get acCardBody => _t(13, 400, color: inkSoft, height: 1.5);

  static TextStyle get sectionLabel =>
      _t(10, 600, letterSpacing: 0.85, color: inkFaint);

  // Profile
  static TextStyle get printName => _t(15, 600, letterSpacing: -0.15);
  static TextStyle get rowTitle => _t(15, 560, letterSpacing: -0.12);
  static TextStyle get rowValue => _t(13, 460, color: inkSoft);
  static TextStyle get note =>
      _t(13, 400, letterSpacing: -0.026, height: 1.5, color: inkSoft);
  static TextStyle get factTitle =>
      _t(15, 600, letterSpacing: -0.18, height: 1.32);
  static TextStyle get link =>
      _t(13, 520, letterSpacing: -0.026, color: inkSoft);
  static TextStyle get idLabel => _t(13, 520, color: inkSoft);
  static TextStyle get idValue => _t(14.5, 600,
      letterSpacing: 1.015, features: const [FontFeature.tabularFigures()]);
  static TextStyle get version => _t(12, 450, color: inkFaint);

  // Settings pages
  static TextStyle get pageBarTitle => _t(15, 650, letterSpacing: -0.2);
  static TextStyle get pageTitle => _t(30, 620, letterSpacing: -0.9);
  static TextStyle get pageLead =>
      _t(16, 400, letterSpacing: -0.16, height: 1.45, color: inkSoft);
  static TextStyle get pageSoft => _t(13, 400, height: 1.5, color: inkFaint);
  static TextStyle get pageFact => _t(14.5, 400, height: 1.45);
  static TextStyle get storageTotal => _t(35, 580, letterSpacing: -1.7);

  static TextStyle get pageSubhead => _t(13, 600);
  static TextStyle get holdLabel => _t(15.5, 600, color: warn);
  static TextStyle get sheetTitle => _t(19, 600, letterSpacing: -0.38);
  static TextStyle get sheetRow => _t(16, 540);
  static TextStyle get footMark => _t(12, 480, color: inkFaint);

  // Backup
  static const Color codeChip = Color(0x0A1C1917);
  static TextStyle get codeBrand =>
      _t(10.5, 650, letterSpacing: 0.95, color: inkSoft);
  static TextStyle get codeNumber => _t(9.5, 600,
      color: inkFaint, features: const [FontFeature.tabularFigures()]);
  static TextStyle get codeGroup => _t(15, 600,
      height: 20 / 15, features: const [FontFeature.tabularFigures()]);
  static TextStyle get codeInput => _t(17, 620,
      height: 22 / 17, features: const [FontFeature.tabularFigures()]);
  static TextStyle get welcomeTitle => _t(34, 640, letterSpacing: -1.1);

  static TextStyle get textAction => _t(14.5, 540, color: inkSoft);
  static TextStyle get fieldText => _t(17, 460, letterSpacing: -0.17);
  static TextStyle get fieldLabel => _t(17, 420, color: inkSoft);
  static const Color fieldFill = Color(0x0E1C1917);
  static const Color fieldFillFocus = Color(0xE6FDFCFA);

  static const double wordmarkHeight = 90;

  static const TextStyle lead = TextStyle(
    fontSize: 18.6,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.11,
    height: 1.46,
    color: inkSoft,
  );

  static const TextStyle input = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.17,
    color: ink,
  );

  static const TextStyle otpDigit = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w600,
    height: 1,
    color: ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle ctaLabel = TextStyle(
    fontSize: 16.3,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.03,
    color: ctaInk,
  );

  static const TextStyle confirmTitle = TextStyle(
    fontSize: 25.6,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.51,
    color: ink,
  );

  static const TextStyle confirmSub = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: inkSoft,
  );

  // Each route must set dark icons against the cream background
  static const SystemUiOverlayStyle overlayOnGround = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: ground,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle overlayOnPeek = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  );

  // Motion
  // Wash exponents shape the linear develop progress
  static const Duration develop = Duration(milliseconds: 1300);
  static const Duration cardStagger = Duration(milliseconds: 70);
  static const Duration cardStaggerOffset = Duration(milliseconds: 60);

  static const Curve easeSoft = Cubic(0.16, 1, 0.3, 1);
  static const Curve easeOut = Cubic(0.22, 1, 0.36, 1);
  static const Duration quick = Duration(milliseconds: 200);
  static const Duration crossfade = Duration(milliseconds: 620);
  static const Duration springSoft = Duration(milliseconds: 760);
  static const Duration springSnappy = Duration(milliseconds: 320);

  // Scale feedback replaces disabled ink effects
  static const double pressScale = 0.96;

  // Warm glass keeps the shelf visible during album creation
  static const double glassBlur = 16;
  static const double glassSaturation = 0.92;
  static const Color glassScrim = Color(0x801E160F);
  static const Color glassInk = Color(0xFFFFFFFF);
  static const Color glassInkSoft = Color(0x75FFFFFF);
  static const Color glassInkFaint = Color(0x6BFFFFFF);
  static const Color glassFill = Color(0x21FFFFFF);
  static const Color glassHairline = Color(0x24FFFFFF);
  static const Color glassHairlineStrong = Color(0x38FFFFFF);
  // A heart that is on, over a photo or dark glass
  static const Color heart = Color(0xFFFF3B40);
  // Raised warning color for the dark glass scrim
  static const Color warnGlass = Color(0xFFFFB4A6);
  // Quieter warning for a destructive action among calm ones
  static const Color warnGlassSoft = Color(0xFFECC5B7);

  static const double peekBlur = 18;
  static const double peekSaturation = 0.9;
  static const Color peekScrim = Color(0x85181410);
  // Lighter than the photo peek so the shelf still reads behind it
  static const double shelfPeekBlur = 9;
  static const Color shelfPeekScrim = Color(0x57181410);
  static const double shieldBlur = 40;
  // Dark, so it hands over to the black card Android shows in recents
  static const Color shieldScrim = Color(0xD91A1512);

  // Hearts and photo notes on the dark glass
  static const Color talkInk = Color(0xEBFFFFFF);
  static TextStyle get talkBase =>
      _t(14, 400, letterSpacing: 0, color: glassInk);
  static TextStyle get talkBar => _t(14, 540, letterSpacing: 0, color: talkInk);
  static TextStyle get talkBarCount => _t(14, 400,
      letterSpacing: 0,
      color: const Color(0xC7FFFFFF),
      features: const [FontFeature.tabularFigures()]);
  static TextStyle get talkTitle =>
      _t(21, 590, letterSpacing: -0.6, color: glassInk);
  static TextStyle get talkTitleCount =>
      _t(14, 590, letterSpacing: -0.6, color: const Color(0xB3FFFFFF));
  static TextStyle get talkHeartsTitle =>
      _t(21, 600, letterSpacing: -0.6, color: glassInk);
  static TextStyle get talkHeartsCount =>
      _t(14, 500, letterSpacing: -0.6, color: glassInkSoft);
  static TextStyle get talkWho =>
      _t(13.5, 580, letterSpacing: 0, color: glassInk);
  static TextStyle get talkWhoRest =>
      _t(13.5, 450, letterSpacing: 0, color: const Color(0xADFFFFFF));
  static TextStyle get talkName =>
      _t(13, 620, letterSpacing: 0, color: glassInk);
  static TextStyle get talkTime =>
      _t(12, 400, letterSpacing: 0, color: glassInkSoft);
  static TextStyle get talkText => _t(14.5, 400,
      letterSpacing: -0.15, height: 1.42, color: const Color(0xE6FFFFFF));
  static TextStyle get talkDelete =>
      _t(12.5, 560, letterSpacing: 0, color: warnGlassSoft);
  static TextStyle get talkField =>
      _t(15, 400, letterSpacing: 0, height: 20 / 15, color: glassInk);
  static TextStyle get talkEmpty =>
      _t(14, 400, letterSpacing: 0, color: glassInkSoft);
  static TextStyle get talkNotice =>
      _t(12.5, 400, letterSpacing: 0, height: 1.4, color: glassInkSoft);
  static TextStyle get talkPerson =>
      _t(15, 560, letterSpacing: 0, color: glassInk);
  static TextStyle get talkAction =>
      _t(13, 560, letterSpacing: 0, color: const Color(0x80FFFFFF));
  static TextStyle get trayLabel => _t(12, 500,
      letterSpacing: 0,
      color: const Color(0xE0FFFFFF),
      features: const [FontFeature.tabularFigures()]);

  // Luminance preserving saturation matrix
  static List<double> saturation(double s) {
    const rw = 0.213, gw = 0.715, bw = 0.072;
    final sr = (1 - s) * rw, sg = (1 - s) * gw, sb = (1 - s) * bw;
    return <double>[
      sr + s, sg, sb, 0, 0, //
      sr, sg + s, sb, 0, 0, //
      sr, sg, sb + s, 0, 0, //
      0, 0, 0, 1, 0,
    ];
  }
}
