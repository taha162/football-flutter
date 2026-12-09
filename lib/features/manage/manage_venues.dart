import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/media.dart' show currentPosition;
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show dbCode;
import '../../data/venue_manage.dart';
import '../../data/venues.dart' show areas, cities;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/venue_card.dart';

/// The venues the member runs (the site's /manage/venues): each with its
/// role and its dashboard, and adding a new one.
class ManageVenuesScreen extends ConsumerStatefulWidget {
  const ManageVenuesScreen({super.key});

  @override
  ConsumerState<ManageVenuesScreen> createState() => _ManageVenuesScreenState();
}

class _ManageVenuesScreenState extends ConsumerState<ManageVenuesScreen> {
  List<({String role, VenueCard venue})>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final rows = await myVenues(me);
      if (mounted) {
        setState(() {
          _rows = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    final columns = MediaQuery.sizeOf(context).width >= 600 ? 3 : 2;
    return Scaffold(
      appBar: AppBar(title: Text(st('venueDashboard.title'))),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              sliver: SliverList.list(
                children: [
                  T(st('venueDashboard.description'), muted: true),
                  const SizedBox(height: 12),
                  WideButton(icon: PhBold.plus, label: st('venueDashboard.add'), onTap: () => context.push('/manage/venue-new').then((_) => _load())),
                  if (_error != null) ...[const SizedBox(height: 12), Notice(_error!)],
                ],
              ),
            ),
            if (rows == null)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.list(children: const [Skeleton(height: 220, radius: 22), SizedBox(height: 14), Skeleton(height: 220, radius: 22)]),
              )
            else if (rows.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: PhFill.mapPinArea, title: st('venueDashboard.empty'), body: st('venueDashboard.emptyBody')),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 16,
                    mainAxisExtent: 268,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    void open() => context.push('/manage/venue/${r.venue.id}').then((_) => _load());
                    return Rise(
                      index: i,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: VenueTile(venue: r.venue, onTap: open),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Flexible(child: Tag(st('venueDashboard.role.${r.role}'), tone: c.accentText)),
                              const Spacer(),
                              Tap(
                                onTap: open,
                                label: st('venueDashboard.manage'),
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(PhFill.gear, size: 16, color: c.accentText),
                                      const SizedBox(width: 4),
                                      T(st('venueDashboard.manage'), size: 13, weight: FontWeight.w700, color: c.accentText),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Adding a venue (the site's /manage/venues/new): one court comes with it,
/// bookable once the venue is verified; with several, the courts are added
/// next in its dashboard.
class NewVenueScreen extends ConsumerStatefulWidget {
  const NewVenueScreen({super.key});

  @override
  ConsumerState<NewVenueScreen> createState() => _NewVenueScreenState();
}

class _NewVenueScreenState extends ConsumerState<NewVenueScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _create(VenueInput v, VenueFormExtra extra) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await VenueActions.create(v);
      if (!extra.several) {
        final court = extra.court;
        await VenueActions.upsertField(
          id,
          name: st('venueForm.courtName'),
          surface: court.surface,
          formats: court.formats,
          covered: court.covered,
          lights: court.lights,
          price: court.price,
        );
      }
      HapticFeedback.mediumImpact();
      await ref.read(authProvider).refreshProfile();
      if (!mounted) return;
      context.pushReplacement('/manage/venue/$id', extra: extra.several ? 'fields' : 'bookings');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(dbCode(e));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final city = ref.watch(authProvider.select((a) => a.profile?.cityId));
    return FormPage(
      title: st('venueDashboard.newTitle'),
      children: [
        T(st('venueDashboard.newDescription'), muted: true),
        Notice(st('venueDashboard.ownershipNote'), tone: Tone.info),
        VenueForm(
          creating: true,
          initial: VenueInput(name: '', cityId: city ?? ''),
          busy: _busy,
          error: _error,
          onSubmit: _create,
        ),
      ],
    );
  }
}

/// The one court a new venue comes with.
class Court {
  const Court({required this.surface, required this.formats, required this.price, required this.covered, required this.lights});

  final String surface;
  final List<String> formats;
  final num price;
  final bool covered, lights;
}

typedef VenueFormExtra = ({bool several, Court court, BookingSettings? settings});

final _digits = FilteringTextInputFormatter.digitsOnly;
final _coordinate = FilteringTextInputFormatter.allow(RegExp(r'[-0-9.]'));

String? _trimmed(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

/// A venue's details (the site's VenueForm): name, place, coordinates,
/// contacts, description, facilities; a new venue also says how many courts
/// it has (one: its details come here); an existing one has its booking
/// settings.
class VenueForm extends StatefulWidget {
  const VenueForm({super.key, required this.initial, this.settings, this.creating = false, required this.busy, this.error, required this.onSubmit});

  final VenueInput initial;
  final BookingSettings? settings;
  final bool creating, busy;
  final String? error;
  final void Function(VenueInput v, VenueFormExtra extra) onSubmit;

  @override
  State<VenueForm> createState() => _VenueFormState();
}

class _VenueFormState extends State<VenueForm> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _address = TextEditingController(text: widget.initial.address);
  late final _lat = TextEditingController(text: widget.initial.latitude?.toString());
  late final _lng = TextEditingController(text: widget.initial.longitude?.toString());
  late final _phone = TextEditingController(text: widget.initial.phone);
  late final _whatsapp = TextEditingController(text: widget.initial.whatsapp);
  late final _description = TextEditingController(text: widget.initial.description);
  late final _price = TextEditingController();
  late final _policy = TextEditingController(text: widget.settings?.cancellationPolicy);
  late final _numbers = {
    'buffer': TextEditingController(text: '${widget.settings?.bufferMinutes ?? 0}'),
    'notice': TextEditingController(text: '${widget.settings?.minNoticeMinutes ?? 0}'),
    'advance': TextEditingController(text: '${widget.settings?.maxAdvanceDays ?? 0}'),
    'deadline': TextEditingController(text: '${widget.settings?.cancellationDeadlineHours ?? 0}'),
  };
  late String _city = widget.initial.cityId;
  late String? _area = widget.initial.areaId;
  late Set<String> _facilities = {...widget.initial.facilities};
  late bool _autoConfirm = widget.settings?.autoConfirm ?? false;
  bool _several = false;
  String _surface = 'artificial_turf';
  Set<String> _formats = {'5v5'};
  bool _covered = false, _lights = true;
  List<({String id, String name})> _cities = const [];
  List<({String id, String cityId, String name})> _areas = const [];

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _price]) {
      c.addListener(() => setState(() {}));
    }
    cities().then((v) => mounted ? setState(() => _cities = v) : null, onError: (_) {});
    areas().then((v) => mounted ? setState(() => _areas = v) : null, onError: (_) {});
  }

  @override
  void dispose() {
    for (final c in [_name, _address, _lat, _lng, _phone, _whatsapp, _description, _price, _policy, ..._numbers.values]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _locating = false;
  String? _locationProblem;

  /// Standing at the venue: the phone's position fills the coordinates.
  Future<void> _here() async {
    setState(() {
      _locating = true;
      _locationProblem = null;
    });
    final spot = await currentPosition();
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (spot.error != null) {
        _locationProblem = spot.error == 'location_denied' ? 'اسمح للتطبيق بمعرفة موقعك من إعدادات الهاتف.' : st('messages.locationFailed');
      } else {
        _lat.text = spot.lat!.toStringAsFixed(6);
        _lng.text = spot.lng!.toStringAsFixed(6);
      }
    });
  }

  bool get _valid => _name.text.trim().length >= 2 && _city.isNotEmpty && (!widget.creating || _several || (int.tryParse(_price.text) ?? 0) > 0);

  int _n(String k) => int.tryParse(_numbers[k]!.text) ?? 0;

  void _submit() {
    FocusScope.of(context).unfocus();
    widget.onSubmit(
      VenueInput(
        name: _name.text.trim(),
        cityId: _city,
        areaId: _area,
        description: _trimmed(_description),
        address: _trimmed(_address),
        latitude: double.tryParse(_lat.text.trim()),
        longitude: double.tryParse(_lng.text.trim()),
        phone: _trimmed(_phone),
        whatsapp: _trimmed(_whatsapp),
        facilities: venueFacilities.where(_facilities.contains).toList(),
      ),
      (
        several: _several,
        court: Court(
          surface: _surface,
          formats: venueFormats.where(_formats.contains).toList(),
          price: int.tryParse(_price.text) ?? 0,
          covered: _covered,
          lights: _lights,
        ),
        settings: widget.settings == null
            ? null
            : BookingSettings(
                autoConfirm: _autoConfirm,
                bufferMinutes: _n('buffer'),
                minNoticeMinutes: _n('notice'),
                maxAdvanceDays: _n('advance'),
                cancellationDeadlineHours: _n('deadline'),
                cancellationPolicy: _trimmed(_policy),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cityAreas = _areas.where((a) => a.cityId == _city).toList();
    const gap = SizedBox(height: 16);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.error != null) ...[Notice(widget.error!), gap],
        Field(label: st('venueForm.name'), controller: _name, maxLength: 100, action: TextInputAction.next),
        gap,
        Select<String>(
          label: st('teams.city'),
          options: [for (final c in _cities) (c.id, c.name)],
          value: _city.isEmpty ? null : _city,
          onChanged: (v) => setState(() {
            _city = v;
            _area = null;
          }),
        ),
        if (cityAreas.isNotEmpty) ...[
          gap,
          Select<String>(
            label: st('teams.area'),
            options: [('', st('teams.anyArea')), for (final a in cityAreas) (a.id, a.name)],
            value: _area ?? '',
            onChanged: (v) => setState(() => _area = v.isEmpty ? null : v),
          ),
        ],
        gap,
        Field(label: st('venueForm.address'), controller: _address, maxLength: 300, action: TextInputAction.next),
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                label: st('venueForm.latitude'),
                controller: _lat,
                placeholder: '33.31',
                ltr: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                formatters: [_coordinate],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Field(
                label: st('venueForm.longitude'),
                controller: _lng,
                placeholder: '44.36',
                ltr: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                formatters: [_coordinate],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        T(st('venueForm.coordsHint'), muted: true, size: 12),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SmallButton(
            icon: PhFill.navigationArrow,
            label: _locating ? st('messages.locating') : 'أنا في الملعب الآن: موقعي الحالي',
            busy: _locating,
            onTap: _here,
          ),
        ),
        if (_locationProblem != null) ...[const SizedBox(height: 6), T(_locationProblem!, size: 12, color: context.colors.danger)],
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                label: st('venueForm.phone'),
                controller: _phone,
                ltr: true,
                keyboardType: TextInputType.phone,
                maxLength: 20,
                autofill: const [AutofillHints.telephoneNumber],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Field(label: st('venueForm.whatsapp'), controller: _whatsapp, ltr: true, keyboardType: TextInputType.phone, maxLength: 20),
            ),
          ],
        ),
        T(st('venueForm.phoneHint'), muted: true, size: 12),
        gap,
        Field(label: st('venueForm.description'), controller: _description, lines: 4, maxLength: 2000, keyboardType: TextInputType.multiline),
        gap,
        T(st('venueForm.facilities'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(
          multiple: true,
          options: [for (final f in venueFacilities) (f, st('venuePage.facility.$f'))],
          selected: _facilities,
          onChanged: (v) => setState(() => _facilities = v),
        ),
        if (widget.creating) ...[
          gap,
          Panel(
            gap: 14,
            children: [
              T(st('venueForm.courts'), weight: FontWeight.w700),
              Segmented<bool>(
                options: [(false, st('venueForm.courtsOne')), (true, st('venueForm.courtsSeveral'))],
                value: _several,
                onChanged: (v) => setState(() => _several = v),
              ),
              if (_several) T(st('venueForm.courtsSeveralHint'), muted: true, size: 13),
              if (!_several) ...[
                T(st('venueForm.courtDetails'), weight: FontWeight.w700),
                Field(
                  label: st('venueDashboard.pricePerHour'),
                  hint: st('venueDashboard.currencyHint'),
                  controller: _price,
                  keyboardType: TextInputType.number,
                  maxLength: 9,
                  formatters: [_digits],
                ),
                CourtChoices(
                  surface: _surface,
                  formats: _formats,
                  covered: _covered,
                  lights: _lights,
                  onSurface: (v) => setState(() => _surface = v),
                  onFormats: (v) => setState(() => _formats = v),
                  onCovered: (v) => setState(() => _covered = v),
                  onLights: (v) => setState(() => _lights = v),
                ),
              ],
            ],
          ),
        ],
        if (widget.settings != null) ...[
          gap,
          Panel(
            gap: 14,
            children: [
              T(st('venueForm.bookingSettings'), weight: FontWeight.w700, size: 16),
              T(st('venueForm.bookingInSite'), muted: true, size: 13),
              for (final (k, label, hint) in [
                ('buffer', 'venueForm.buffer', 'venueForm.bufferHint'),
                ('notice', 'venueForm.minNotice', null),
                ('advance', 'venueForm.maxAdvance', null),
                ('deadline', 'venueForm.cancellationDeadline', null),
              ])
                Field(
                  label: st(label),
                  hint: hint == null ? null : st(hint),
                  controller: _numbers[k]!,
                  keyboardType: TextInputType.number,
                  maxLength: 5,
                  formatters: [_digits],
                ),
              SwitchRow(label: st('venueForm.autoConfirm'), value: _autoConfirm, onChanged: (v) => setState(() => _autoConfirm = v)),
              Field(label: st('venueForm.cancellationPolicy'), controller: _policy, lines: 3, maxLength: 1000, keyboardType: TextInputType.multiline),
            ],
          ),
        ],
        const SizedBox(height: 20),
        PrimaryButton(
          label: widget.creating ? st('venueForm.create') : st('venueForm.save'),
          busy: widget.busy,
          onPressed: _valid && !widget.busy ? _submit : null,
        ),
      ],
    );
  }
}

/// A court's surface, sizes, roof and lights.
class CourtChoices extends StatelessWidget {
  const CourtChoices({
    super.key,
    required this.surface,
    required this.formats,
    required this.covered,
    required this.lights,
    required this.onSurface,
    required this.onFormats,
    required this.onCovered,
    required this.onLights,
  });

  final String surface;
  final Set<String> formats;
  final bool covered, lights;
  final ValueChanged<String> onSurface;
  final ValueChanged<Set<String>> onFormats;
  final ValueChanged<bool> onCovered, onLights;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        T(st('venueDashboard.surface'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(
          options: [for (final s in venueSurfaces) (s, st('venuePage.surface.$s'))],
          selected: {surface},
          onChanged: (v) => v.isEmpty ? null : onSurface(v.first),
        ),
        const SizedBox(height: 14),
        T(st('venueDashboard.formats'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(multiple: true, options: [for (final f in venueFormats) (f, f.replaceFirst('v', ' × '))], selected: formats, onChanged: onFormats),
        const SizedBox(height: 6),
        SwitchRow(label: st('venuePage.covered'), value: covered, onChanged: onCovered),
        SwitchRow(label: st('venuePage.lights'), value: lights, onChanged: onLights, divider: true),
      ],
    );
  }
}
