import 'package:flutter/foundation.dart';

/// True while a call holds the microphone and the speaker. Videos and voice
/// notes played meanwhile then mix with the call instead of taking the
/// phone's sound from it (which would cut the call's audio on iPhone).
final callAudioActive = ValueNotifier<bool>(false);
