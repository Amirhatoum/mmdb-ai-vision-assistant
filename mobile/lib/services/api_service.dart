import 'dart:io';

import 'package:http/http.dart' as http;

class ApiService {
  static const String baseUrl = String.fromEnvironment(
    'MMDB_API_URL',
    defaultValue: 'http://10.0.2.2:8080',
  );

  static const String accessToken = String.fromEnvironment('MMDB_ACCESS_TOKEN');

  Future<http.Response> checkHealth() async {
    final url = Uri.parse('$baseUrl/health');
    return await http.get(url);
  }

  Future<http.Response> uploadFrame(String imagePath) async {
    final url = Uri.parse('$baseUrl/upload-frame');

    return http.post(
      url,
      headers: {
        'Content-Type': 'image/jpeg',
        'Authorization': 'Bearer $accessToken',
      },
      body: await File(imagePath).readAsBytes(),
    );
  }
}
