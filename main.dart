import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

// The client ID of your WEB OAuth client (not the Android one).
// The GitHub build passes it in. If you build on a computer, paste it below.
const webClientId = String.fromEnvironment(
  'WEB_CLIENT_ID',
  defaultValue: 'PASTE_WEB_CLIENT_ID.apps.googleusercontent.com',
);

const scopes = [
  'https://www.googleapis.com/auth/classroom.courses.readonly',
  'https://www.googleapis.com/auth/classroom.coursework.me.readonly',
];

// How many hours before a deadline to send a reminder.
const reminderHours = [24, 2];

final notifications = FlutterLocalNotificationsPlugin();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  await notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ),
  );
  await GoogleSignIn.instance.initialize(serverClientId: webClientId);
  runApp(const MyApp());
}

class Assignment {
  Assignment(this.id, this.course, this.title, this.due, this.link);

  final String id;
  final String course;
  final String title;
  final DateTime? due; // in UTC
  final String link;
}

/// Classroom sends dates and times in UTC and leaves out zero values.
DateTime? parseDue(Map<String, dynamic> work) {
  final date = work['dueDate'];
  if (date == null) return null;
  final time = work['dueTime'] ?? {};
  return DateTime.utc(date['year'], date['month'], date['day'],
      time['hours'] ?? 0, time['minutes'] ?? 0);
}

/// Reads every page of a Classroom list request.
Future<List<dynamic>> fetchAll(String token, String path, String key,
    [Map<String, String> params = const {}]) async {
  final items = <dynamic>[];
  String? pageToken;
  do {
    final uri = Uri.https('classroom.googleapis.com', '/v1/$path', {
      ...params,
      if (pageToken != null) 'pageToken': pageToken,
    });
    final response =
        await http.get(uri, headers: {'Authorization': 'Bearer $token'});
    if (response.statusCode != 200) {
      throw Exception(
          'Classroom error ${response.statusCode}: ${response.body}');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    items.addAll((data[key] as List?) ?? []);
    pageToken = data['nextPageToken'] as String?;
  } while (pageToken != null);
  return items;
}

/// Unsubmitted assignments, earliest deadline first.
Future<List<Assignment>> loadPending(String token) async {
  final pending = <Assignment>[];
  final courses = await fetchAll(token, 'courses', 'courses',
      {'studentId': 'me', 'courseStates': 'ACTIVE'});

  for (final course in courses) {
    final base = 'courses/${course['id']}/courseWork';
    final submissions = await fetchAll(token, '$base/-/studentSubmissions',
        'studentSubmissions', {'userId': 'me'});
    final done = {
      for (final s in submissions)
        if (s['state'] == 'TURNED_IN' || s['state'] == 'RETURNED')
          s['courseWorkId']
    };
    for (final work in await fetchAll(token, base, 'courseWork')) {
      if (done.contains(work['id'])) continue;
      pending.add(Assignment(work['id'], course['name'], work['title'],
          parseDue(work), work['alternateLink'] ?? ''));
    }
  }

  final noDate = DateTime.utc(9999); // no due date goes last
  pending.sort((a, b) => (a.due ?? noDate).compareTo(b.due ?? noDate));
  return pending;
}

/// Replaces all scheduled reminders with ones for the current list.
Future<void> scheduleReminders(List<Assignment> items) async {
  await notifications.cancelAll();
  final now = DateTime.now().toUtc();
  final india = tz.getLocation('Asia/Kolkata');
  const details = NotificationDetails(
    android: AndroidNotificationDetails(
      'deadlines',
      'Assignment deadlines',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  var id = 0;
  for (final item in items) {
    final due = item.due;
    if (due == null) continue;
    for (final hours in reminderHours) {
      final alertAt = due.subtract(Duration(hours: hours));
      if (alertAt.isBefore(now)) continue;
      await notifications.zonedSchedule(
        id: id++,
        title: 'Due in $hours hours: ${item.title}',
        body: item.course,
        scheduledDate: tz.TZDateTime.from(alertAt, india),
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}

String dueText(DateTime? due) {
  if (due == null) return 'No due date';
  final local = due.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final prefix = local.isBefore(DateTime.now()) ? 'Overdue, was due' : 'Due';
  return '$prefix ${local.day}/${local.month}/${local.year} '
      'at ${two(local.hour)}:${two(local.minute)}';
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Classroom Reminder',
        theme: ThemeData(colorSchemeSeed: Colors.green),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  GoogleSignInAccount? user;
  List<Assignment>? items;
  String? error;
  bool loading = false;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    // Refresh every time you come back to the app.
    lifecycle = AppLifecycleListener(onResume: () => sync());
    sync();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  /// [interactive] is true only when a button was tapped.
  Future<void> sync({bool interactive = false}) async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      var account = user ??
          await GoogleSignIn.instance.attemptLightweightAuthentication();
      if (account == null) {
        if (!interactive) return;
        account =
            await GoogleSignIn.instance.authenticate(scopeHint: scopes);
      }
      user = account;

      var auth =
          await account.authorizationClient.authorizationForScopes(scopes);
      if (auth == null) {
        if (!interactive) return;
        auth = await account.authorizationClient.authorizeScopes(scopes);
      }

      final result = await loadPending(auth.accessToken);
      await notifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      await scheduleReminders(result);
      items = result;
    } catch (e) {
      error = '$e';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pending assignments'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: loading ? null : () => sync(interactive: true),
          ),
        ],
      ),
      body: Column(
        children: [
          if (loading) const LinearProgressIndicator(),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(error!),
            ),
          Expanded(
            child: list == null
                ? Center(
                    child: FilledButton(
                      onPressed:
                          loading ? null : () => sync(interactive: true),
                      child: const Text('Connect Google Classroom'),
                    ),
                  )
                : list.isEmpty
                    ? const Center(child: Text('Nothing pending.'))
                    : ListView(
                        children: [
                          for (final item in list)
                            ListTile(
                              title: Text(item.title),
                              subtitle: Text(
                                  '${item.course}\n${dueText(item.due)}'),
                              isThreeLine: true,
                              trailing: const Icon(Icons.open_in_new),
                              onTap: () => launchUrl(
                                Uri.parse(item.link),
                                mode: LaunchMode.externalApplication,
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
