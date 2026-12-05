import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'site_api.dart';

/// A picture from the phone (gallery or camera), made smaller on the phone
/// before it travels, as the site does in the browser: at most [max] pixels on
/// its longer side, JPEG. Null when the member cancels or refuses access.
Future<XFile?> pickPicture(ImageSource source, {double max = 1600}) async {
  try {
    return await ImagePicker().pickImage(source: source, maxWidth: max, maxHeight: max, imageQuality: 82, requestFullMetadata: false);
  } catch (_) {
    // No permission, no camera: nothing picked.
    return null;
  }
}

/// Sends a form with one file to the site's app endpoints, as the signed-in
/// member (the site checks the picture itself, as for its own pages).
Future<SiteResult> siteUpload(String path, {required String field, XFile? file, Map<String, String> fields = const {}}) async {
  try {
    final req = http.MultipartRequest('POST', Uri.parse('$siteUrl$path'))
      ..headers['Accept'] = 'application/json'
      ..fields.addAll(fields);
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    // No file: a request that only carries fields (removing a picture).
    if (file != null) {
      final name = file.name.isEmpty ? '$field.jpg' : file.name;
      req.files.add(http.MultipartFile.fromBytes(field, await file.readAsBytes(), filename: name));
    }
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 60)));
    final json = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    return SiteResult(json, error: json['error'] as String? ?? (res.statusCode >= 400 ? 'upload_failed' : null));
  } catch (_) {
    return const SiteResult({}, error: 'network');
  }
}
