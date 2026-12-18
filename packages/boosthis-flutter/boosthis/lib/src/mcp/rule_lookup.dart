// A RULE THIS KIT RELEASE DOES NOT CARRY, ASKED OF BOOSTHIS.
//
// The built-in book is frozen at release, but a person keeps approving rules
// after it. Boosthis's fix address already serves an approved rule by id, so
// an id this release does not know is ASKED for instead of refused. Three
// answers, never two:
//
//   - found: the title, when-to-apply line and fix exactly as Boosthis sent
//     them, labelled as not built into this kit release (with the approval
//     date only when Boosthis sent one);
//   - absent: today's unknown-rule refusal, now saying Boosthis was asked;
//   - unchecked: no key, refused, rate limited, unreachable or unreadable. It
//     says the rule may still exist, so it never reads as absent.
//
// Two refusals are neither of those, and are told apart by the body Boosthis
// sends with them, never by the status alone:
//
//   - retired: a 410, a person took the rule out of service. The answer says
//     so and why, and names the rule that replaced it so the assistant fetches
//     that one. Never "unknown", never a retry.
//   - held: the copy lock declined to hand this fix over (a rule the project
//     never reported, or an allowance spent). The answer quotes the lock's own
//     reason. Never "unknown".
//
// The rule list adds the approved rules for this language the same way, with
// a short bounded wait so a slow Boosthis never holds the list up.
//
// Nothing here is stored: the fix text is returned to the caller and dropped.
// Wording, wire and reason codes are the same in every kit:
// lib/kit-rule-lookup-contract.json, held by
// scripts/src/__tests__/kit-rule-lookup-parity.test.ts.

import 'dart:async';
import 'dart:convert' as convert;

import '../core/json.dart';
import '../core/project_key.dart' show ProjectKeyResolver;
import '../core/runtime_flags.dart';
import '../core/start_announce.dart' show StartAnnounce;
import '../core/telemetry.dart';
import '../core/transmit.dart';

/// What get_rule does with an id this kit release does not carry: either
/// [answer], returned as the tool's result (found, unchecked, retired or
/// held), or
/// [absentMessage], thrown as the same tool error the unknown-rule refusal
/// always was.
class RuleLookupAnswer {
  RuleLookupAnswer.answered(Map<String, Object?> this.answer)
      : absentMessage = null;
  RuleLookupAnswer.absent(String this.absentMessage) : answer = null;

  final Map<String, Object?>? answer;
  final String? absentMessage;
}

/// What one exchange means to the lookup: Boosthis could not be asked
/// ([reason]), answered with a status other than 200 (with the readable body
/// of a refusal that can say the rule was retired or held, [refusal]), or sent
/// a 200 whose answer is a JSON object ([body]).
class _Asked {
  const _Asked.failed(String this.reason)
      : status = 0,
        body = null,
        refusal = null;
  const _Asked.status(this.status)
      : reason = null,
        body = null,
        refusal = null;
  const _Asked.refused(this.status, Map<String, Object?> this.refusal)
      : reason = null,
        body = null;
  const _Asked.body(Map<String, Object?> this.body)
      : reason = null,
        status = 200,
        refusal = null;

  final String? reason;
  final int status;
  final Map<String, Object?>? body;
  final Map<String, Object?>? refusal;
}

/// The rule lookup. Static-only.
class RuleLookup {
  RuleLookup._();

  static const String foundDatedLead = 'Approved by a person on ';
  static const String foundDatedTail = ', not built into this kit release.';
  static const String foundUndated = 'Served by Boosthis, not built into this kit release. Boosthis sent no approval date with it.';
  static const String absentLead = 'unknown rule id: ';
  static const String absentTail = ' (not built into this kit release, and Boosthis has no live rule with this id for this language)';
  static const String uncheckedNote = 'Not built into this kit release, and Boosthis could not be asked about it, so this rule may still exist: a person may have approved it since this release. lookup_reason says why Boosthis could not be asked.';
  static const String listListedNote = 'Built-in rules of this kit release first, then the rules a person approved since, as Boosthis listed them just now. Each of those carries built_in false and its own note.';
  static const String listUncheckedNote = 'Built-in rules of this kit release only. Rules a person approved since this release may be missing, because Boosthis could not be asked for them. approved_rules_reason says why.';
  static const String listNotAskedNote = 'Built-in rules of this kit release only. Rules a person approved since this release carry no category, so a category filter never lists them. Ask without one to see them.';
  static const String retiredNote = 'Retired from the Boosthis rule book, so its advice is not to be followed. retired_because says why, retired_says gives the reason in the words Boosthis sent, and replaced_by names the rule to fetch instead, or is null when nothing replaces it.';
  static const String heldNote = 'Boosthis did not hand this fix over to this project just now. held_reason and held_says give the reason in the words Boosthis sent, so this is not a sign that the rule is missing.';
  static const String listCutNote = 'Boosthis has more rules a person approved for this language than this list carries. approved_rules_left_out says at least how many were left out, because Boosthis did not send the exact number.';

  static const String fixPath = '/rules/fix';
  static const String approvedListPath = '/rules/approved';
  static const int fixTimeoutMs = 5000;
  static const int listTimeoutMs = 1500;
  static const int fixMaxBytes = 100000;
  static const int listMaxBytes = 512000;
  static const int listMaxRules = 200;
  static const int ruleIdMax = 64;

  /// How long past an exchange's own clock a tool waits for it before reading
  /// it as unreachable. The transport bounds itself; this only keeps a stuck
  /// exchange from holding a tool answer.
  static const int waitMarginMs = 250;

  /// Why Boosthis could not be asked. A closed list, the same in every kit.
  static const List<String> reasons = <String>[
    'no-key',
    'refused',
    'rate-limited',
    'unreachable',
    'unreadable',
  ];

  static String? Function(String name)? _environment;

  /// Test seam: read the project key from [read] instead of the process
  /// environment. Null restores the real environment.
  static void setEnvironmentForTests(String? Function(String name)? read) {
    _environment = read;
  }

  // -------------------------------------------------------------------
  // Shapes.
  // -------------------------------------------------------------------

  static final RegExp _idShape = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');
  static final RegExp _dayShape = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

  /// The shape every id in the rule book has: lowercase letters and digits in
  /// runs joined by single hyphens, at most 64 characters. An id outside it
  /// cannot be one Boosthis serves, so it is answered without a request.
  static bool ruleIdShape(String id) =>
      id.isNotEmpty && id.length <= ruleIdMax && _idShape.hasMatch(id);

  /// The calendar day an approval carries, only when it is written
  /// YYYY-MM-DD in its first ten characters. Anything else is no date.
  static String? approvalDate(Object? value) {
    if (value is! String || value.length < 10) return null;
    final head = value.substring(0, 10);
    return _dayShape.hasMatch(head) ? head : null;
  }

  /// The label a rule from Boosthis carries. A date is shown only when sent.
  static String approvalNote(String? date) =>
      date == null ? foundUndated : foundDatedLead + date + foundDatedTail;

  /// The refusal for an id Boosthis was asked about and does not hold.
  static String absentMessage(String id) => absentLead + id + absentTail;

  // -------------------------------------------------------------------
  // get_rule.
  // -------------------------------------------------------------------

  /// get_rule for an id this kit release does not carry.
  static Future<RuleLookupAnswer> lookupUnbuiltRule(
      String id, String runtime) async {
    if (!ruleIdShape(id)) return RuleLookupAnswer.absent(absentMessage(id));
    final key = projectKey();
    if (key == null) return RuleLookupAnswer.answered(_unchecked(id, 'no-key'));
    // Both values are already safe in an address: the id passed the shape
    // above, and the runtime is this kit's own fixed tag.
    final url =
        '${RuntimeFlags.apiBase}$fixPath?ruleId=$id&runtime=$runtime';
    final asked = await _ask(url, key, fixTimeoutMs, fixMaxBytes);
    final reason = asked.reason;
    if (reason != null) {
      return RuleLookupAnswer.answered(_unchecked(id, reason));
    }
    if (asked.status != 200) {
      final refusal = refusalAnswer(asked.status, asked.refusal);
      if (refusal != null) {
        return RuleLookupAnswer.answered(_refusalRule(id, refusal));
      }
      if (asked.status == 404) {
        return RuleLookupAnswer.absent(absentMessage(id));
      }
    }
    final body = asked.body;
    if (body == null) {
      return RuleLookupAnswer.answered(
          _unchecked(id, _statusReason(asked.status)));
    }
    return RuleLookupAnswer.answered(_found(id, body));
  }

  // -------------------------------------------------------------------
  // list_rules.
  // -------------------------------------------------------------------

  /// list_rules: the built-in entries, unchanged and first, then the rules a
  /// person approved since this release for this language when Boosthis lists
  /// them within a short wait. A category filter is answered without asking,
  /// because approved rules carry no category.
  static Future<Map<String, Object?>> listWithApprovedRules(
    List<Map<String, Object?>> builtIn, {
    required List<String> builtInIds,
    required bool categoryFiltered,
    required String runtime,
  }) async {
    if (categoryFiltered) {
      return <String, Object?>{
        'count': builtIn.length,
        'rules': builtIn,
        'approved_rules': 'not-asked',
        'note': listNotAskedNote,
      };
    }
    final key = projectKey();
    if (key == null) return _uncheckedList(builtIn, 'no-key');
    final url = '${RuntimeFlags.apiBase}$approvedListPath?runtime=$runtime';
    final asked = await _ask(url, key, listTimeoutMs, listMaxBytes);
    final reason = asked.reason;
    if (reason != null) return _uncheckedList(builtIn, reason);
    final body = asked.body;
    if (body == null) {
      return _uncheckedList(builtIn, _statusReason(asked.status));
    }
    final listed = body['rules'];
    if (listed is! List) return _uncheckedList(builtIn, 'unreadable');
    return _listedList(builtIn, builtInIds, listed, body['truncated'] == true);
  }

  /// What a refused answer from the fix address means, read from the body
  /// Boosthis sends with it. A 410 is a retired rule whatever its body holds
  /// (a field it does not carry is null); a copy-lock refusal is known by its
  /// own reason code on the status the lock sends it with. Anything else is
  /// null, and the status alone decides, exactly as before.
  static Map<String, Object?>? refusalAnswer(
      int status, Map<String, Object?>? body) {
    final b = body ?? const <String, Object?>{};
    if (status == 410) {
      final state = b['state'];
      final by = b['replacedBy'];
      final rid = by is Map ? by['ruleId'] : null;
      return <String, Object?>{
        'kind': 'retired',
        'retired_because':
            (state == 'wrong' || state == 'superseded') ? state : null,
        'retired_says': _text(b['detail']),
        'replaced_by': (rid is String && ruleIdShape(rid)) ? rid : null,
      };
    }
    final reason = b['reason'];
    final held = (status == 403 && reason == 'rule_not_reported') ||
        (status == 429 &&
            (reason == 'rule_book_sweep_limit' || reason == 'rule_book_held')) ||
        (status == 503 && reason == 'take_not_recorded');
    if (!held) return null;
    return <String, Object?>{
      'kind': 'held',
      'held_reason': reason,
      'held_says': _text(b['detail']),
    };
  }

  // -------------------------------------------------------------------
  // One exchange.
  // -------------------------------------------------------------------

  /// The project key, the one the kit's own outbound calls present. The MCP
  /// server runs as its own process (a developer tool, never linked into the
  /// app) where the kit never starts and so never resolves a key, so the key
  /// is then read the way the app reads it, from the environment. It is read
  /// QUIETLY: the resolver announces a refused key with print, and in the
  /// stdio server stdout is the JSON-RPC pipe, so a key the resolver would
  /// refuse is skipped here without a word, exactly as the resolver skips it.
  static String? projectKey() {
    final started = _clean(Telemetry.effectiveProjectKey);
    if (started != null) return started;
    final read = _environment ?? RuntimeFlags.env;
    for (final name in const <String>[
      ProjectKeyResolver.environmentName,
      'BOOSTHIS_PROJECT_KEY',
      'BOOSTHIS_INVITE_KEY',
    ]) {
      final key = _clean(read(name));
      if (key != null && StartAnnounce.findProjectKeyProblem(key) == null) {
        return key;
      }
    }
    return null;
  }

  static String? _clean(String? key) {
    final trimmed = key?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// One bounded GET with the project key, through the kit's own transport,
  /// never waited for longer than its own clock plus a small margin.
  static Future<_Asked> _ask(
      String url, String key, int timeoutMs, int maxBytes) async {
    try {
      final answer = await Transmit.boundedGet(
        url,
        authToken: key,
        timeoutMs: timeoutMs,
        maxBytes: maxBytes,
      ).timeout(Duration(milliseconds: timeoutMs + waitMarginMs));
      return _askedFrom(answer, maxBytes);
    } catch (_) {
      return const _Asked.failed('unreachable');
    }
  }

  /// What one exchange means to the lookup. A status other than 200 decides
  /// by itself, except where its body can say the rule was retired or the copy
  /// lock held the fix back (a 410, 403, 429 or 503): that body is read under
  /// the same ceiling, and one that cannot be read leaves the status to
  /// decide. A 410 is a retired rule whatever became of its body. The time
  /// limit and a
  /// connection lost partway through the answer are unreachable; an answer
  /// over the ceiling, empty, or not a JSON object is unreadable. The kill
  /// switch's 204 is a status like any other, so it reads as unreadable. A
  /// null answer is the URL guard refusing: nothing left the process.
  static _Asked _askedFrom(BoundedAnswer? answer, int maxBytes) {
    if (answer == null) return const _Asked.failed('unreachable');
    if (answer.status > 0 && answer.status != 200) {
      if (_refusalBodyMatters(answer.status) &&
          answer.cutShort == null &&
          answer.text.isNotEmpty &&
          convert.utf8.encode(answer.text).length <= maxBytes) {
        final refusal = Json.decode(answer.text);
        if (refusal != null) return _Asked.refused(answer.status, refusal);
      }
      return _Asked.status(answer.status);
    }
    if (answer.cutShort == 'too-large') return const _Asked.failed('unreadable');
    // Still arriving at the time limit: Boosthis's answer never reached us.
    if (answer.cutShort != null) return const _Asked.failed('unreachable');
    if (answer.status <= 0) return const _Asked.failed('unreachable');
    if (answer.text.isEmpty ||
        convert.utf8.encode(answer.text).length > maxBytes) {
      return const _Asked.failed('unreadable');
    }
    final body = Json.decode(answer.text);
    if (body == null) return const _Asked.failed('unreadable');
    return _Asked.body(body);
  }

  // -------------------------------------------------------------------
  // Answers.
  // -------------------------------------------------------------------

  static Map<String, Object?> _found(String id, Map<String, Object?> body) {
    final fix = body['fixTemplate'];
    if (fix is! String) return _unchecked(id, 'unreadable');
    // The when-to-apply line and the approval date ride in the answer's
    // approved block, which only a rule a person approved carries. A rule a
    // later kit release ships comes back without one, so it reads undated.
    final block = body['approved'];
    final Map<Object?, Object?> approved =
        block is Map ? block : const <Object?, Object?>{};
    final date = approvalDate(approved['approvedAt']);
    return <String, Object?>{
      'id': id,
      'title': _text(body['title']),
      'when_to_apply': _text(approved['whenToApply']),
      'fix_available': true,
      'fix_template': fix,
      'built_in': false,
      'approved_on': date,
      'lookup': 'found',
      'note': approvalNote(date),
    };
  }

  static Map<String, Object?> _listedList(List<Map<String, Object?>> builtIn,
      List<String> builtInIds, List<Object?> listed, bool truncated) {
    final seen = builtInIds.toSet();
    final added = <Map<String, Object?>>[];
    // A list cut at the cap says so: every entry dropped here is counted, and
    // Boosthis's own truncated flag adds one more it never sent.
    var leftOut = 0;
    for (final item in listed) {
      final entry = _approvedEntry(item);
      if (entry == null) continue;
      final rid = entry['id'] as String;
      if (!seen.add(rid)) continue;
      if (added.length >= listMaxRules) {
        leftOut++;
        continue;
      }
      added.add(entry);
    }
    if (truncated) leftOut++;
    final rules = <Map<String, Object?>>[...builtIn, ...added];
    return <String, Object?>{
      'count': rules.length,
      'rules': rules,
      'approved_rules': 'listed',
      'note': listListedNote,
      if (leftOut > 0) 'approved_rules_left_out': leftOut,
      if (leftOut > 0) 'approved_rules_left_out_note': listCutNote,
    };
  }

  static Map<String, Object?>? _approvedEntry(Object? item) {
    if (item is! Map) return null;
    final rid = item['ruleId'];
    if (rid is! String || !ruleIdShape(rid)) return null;
    final date = approvalDate(item['approvedAt']);
    return <String, Object?>{
      'id': rid,
      'title': _text(item['title']),
      'when_to_apply': _text(item['whenToApply']),
      'built_in': false,
      'approved_on': date,
      'note': approvalNote(date),
    };
  }

  /// A field Boosthis sent as a string, or null: never a claim it did not make.
  static String? _text(Object? value) => value is String ? value : null;

  static String _statusReason(int status) {
    switch (status) {
      case 401:
      case 403:
        return 'refused';
      case 429:
        return 'rate-limited';
      default:
        return 'unreadable';
    }
  }

  static Map<String, Object?> _refusalRule(
      String id, Map<String, Object?> refusal) {
    if (refusal['kind'] == 'retired') {
      return <String, Object?>{
        'id': id,
        'built_in': false,
        'fix_available': false,
        'lookup': 'retired',
        'retired_because': refusal['retired_because'],
        'retired_says': refusal['retired_says'],
        'replaced_by': refusal['replaced_by'],
        'note': retiredNote,
      };
    }
    return <String, Object?>{
      'id': id,
      'built_in': false,
      'fix_available': false,
      'lookup': 'held',
      'held_reason': refusal['held_reason'],
      'held_says': refusal['held_says'],
      'note': heldNote,
    };
  }

  /// The statuses whose body can carry a retired rule or a copy-lock refusal.
  static bool _refusalBodyMatters(int status) =>
      status == 410 || status == 403 || status == 429 || status == 503;

  static Map<String, Object?> _unchecked(String id, String reason) {
    return <String, Object?>{
      'id': id,
      'built_in': false,
      'fix_available': false,
      'lookup': 'unchecked',
      'lookup_reason': reason,
      'note': uncheckedNote,
    };
  }

  static Map<String, Object?> _uncheckedList(
      List<Map<String, Object?>> builtIn, String reason) {
    return <String, Object?>{
      'count': builtIn.length,
      'rules': builtIn,
      'approved_rules': 'unchecked',
      'approved_rules_reason': reason,
      'note': listUncheckedNote,
    };
  }
}
