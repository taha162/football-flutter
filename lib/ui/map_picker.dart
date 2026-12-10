import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/media.dart' show currentPosition;
import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';

/// Where a venue is, picked on a map (OpenStreetMap): the map moves under a
/// fixed pin; "my location" jumps to where the phone is. Null when closed
/// without saving.
Future<({double lat, double lng})?> pickOnMap(BuildContext context, {double? lat, double? lng}) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _MapPicker(start: lat != null && lng != null ? LatLng(lat, lng) : null)));

class _MapPicker extends StatefulWidget {
  const _MapPicker({this.start});

  final LatLng? start;

  @override
  State<_MapPicker> createState() => _MapPickerState();
}

class _MapPickerState extends State<_MapPicker> {
  final _map = MapController();
  // Iraq, whole, until a place is known.
  late LatLng _at = widget.start ?? const LatLng(33.3, 44.0);
  bool _locating = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (widget.start == null) WidgetsBinding.instance.addPostFrameCallback((_) => _here());
  }

  Future<void> _here() async {
    setState(() {
      _locating = true;
      _problem = null;
    });
    final spot = await currentPosition();
    if (!mounted) return;
    setState(() => _locating = false);
    if (spot.error != null) {
      setState(() => _problem = spot.error == 'location_denied' ? 'اسمح للتطبيق بمعرفة موقعك من الإعدادات' : 'تعذّر تحديد موقعك');
      return;
    }
    _map.move(LatLng(spot.lat!, spot.lng!), 17);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _at,
              initialZoom: widget.start == null ? 6 : 17,
              minZoom: 4,
              maxZoom: 19,
              interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              onPositionChanged: (camera, _) => _at = camera.center,
            ),
            children: [TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.almalab.app')],
          ),
          // The pin stays in the middle; its point is the place.
          IgnorePointer(
            child: Center(
              child: Transform.translate(
                offset: const Offset(0, -22),
                child: Icon(
                  PhFill.mapPin,
                  size: 48,
                  color: c.danger,
                  shadows: const [Shadow(color: Colors.black38, blurRadius: 8, offset: Offset(0, 3))],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  GlassIconButton(icon: PhBold.x, label: 'إغلاق', onTap: () => Navigator.of(context).pop()),
                  const Spacer(),
                  if (_problem != null)
                    Flexible(
                      flex: 6,
                      child: LiquidGlass(
                        radius: null,
                        backdrop: true,
                        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: T(_problem!, size: 13)),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // The map's credit, as OpenStreetMap asks.
          Positioned(
            left: 8,
            bottom: bottom + 84,
            child: GestureDetector(
              onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright'), mode: LaunchMode.externalApplication),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                color: Colors.white.withValues(alpha: 0.8),
                child: const Text('© OpenStreetMap', style: TextStyle(fontSize: 10, color: Colors.black87)),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottom + 16,
            child: Row(
              children: [
                GlassIconButton(icon: _locating ? PhBold.dotsThreeVertical : PhBold.navigationArrow, label: 'موقعي', size: 54, onTap: _locating ? null : _here),
                const SizedBox(width: 10),
                Expanded(
                  child: PrimaryButton(
                    label: 'تحديد هذا الموقع',
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      Navigator.of(context).pop((lat: _at.latitude, lng: _at.longitude));
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
