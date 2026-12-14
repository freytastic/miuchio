import 'package:flutter/material.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/ui/shelf/album_print.dart';
import 'package:miuchio/ui/shelf/print_style.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

const double _degrees = 3.141592653589793 / 180;

// Where new photos go, over the shelf while the dock folds to its close. Most
// recent first, since that is usually where they belong
class AlbumChooser extends StatelessWidget {
  final List<AlbumModel> albums;
  final ValueChanged<AlbumModel> onPick;

  const AlbumChooser({super.key, required this.albums, required this.onPick});

  static const title = 'Add photos to';

  static List<AlbumModel> recentFirst(List<AlbumModel> albums) =>
      [...albums]..sort((a, b) => (b.latestActivityAt ?? b.createdAt)
          .compareTo(a.latestActivityAt ?? a.createdAt));

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return ColoredBox(
      color: Warm.ground,
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(22, top + 24, 22, 0),
            sliver: SliverToBoxAdapter(child: Text(title, style: Warm.h1)),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 28, 22, 125),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 20,
                crossAxisSpacing: 16,
                childAspectRatio: 300 / 372,
              ),
              itemCount: albums.length,
              itemBuilder: (context, i) => PressableScale(
                scale: 0.95,
                duration: const Duration(milliseconds: 180),
                curve: Curves.ease,
                onTap: () => onPick(albums[i]),
                child: Transform.rotate(
                  angle: tiltFor(albums[i].id, small: true) * _degrees,
                  child: StillPrint(album: albums[i], size: PrintSize.small),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
