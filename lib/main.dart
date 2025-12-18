import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' show join;
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

// --- THEME CONTROLLER ---
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.system);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  
  // Notification Permissions
  try {
    FirebaseMessaging messaging = FirebaseMessaging.instance;
    await messaging.requestPermission(alert: true, badge: true, sound: true);
  } catch (e) {
    debugPrint("Notification permission error: $e");
  }

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
  ));
  runApp(const MyNotesApp());
}

class MyNotesApp extends StatelessWidget {
  const MyNotesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, mode, _) {
        return MaterialApp(
          title: 'NeoNotes',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            colorSchemeSeed: const Color(0xFF6C63FF),
            scaffoldBackgroundColor: const Color(0xFFF7F9FC),
            iconTheme: const IconThemeData(color: Colors.black87),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            colorSchemeSeed: const Color(0xFF00E5FF),
            scaffoldBackgroundColor: const Color(0xFF101010),
            drawerTheme: const DrawerThemeData(backgroundColor: Color(0xFF121212)),
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          // --- THE AUTH GATE (Check login status) ---
          home: StreamBuilder<User?>(
            stream: FirebaseAuth.instance.authStateChanges(),
            builder: (context, snapshot) {
              if (snapshot.hasData) {
                return const HomeScreen(); // Logged In -> Show Notes
              }
              return const LoginScreen(); // Logged Out -> Show Login Page
            },
          ),
        );
      },
    );
  }
}

// --- CLOUD ENGINE ---
class CloudHelper {
  static final FirebaseAuth _auth = FirebaseAuth.instance;
  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static Future<User?> signInWithGoogle() async {
    try {
      final GoogleSignInAccount? googleUser = await GoogleSignIn().signIn();
      if (googleUser == null) return null;
      final GoogleSignInAuthentication googleAuth = await googleUser.authentication;
      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      return (await _auth.signInWithCredential(credential)).user;
    } catch (e) {
      return null;
    }
  }

  static Future<void> signOut() async {
    await GoogleSignIn().signOut();
    await _auth.signOut();
  }

  static Future<void> uploadNote(Map<String, dynamic> note) async {
    final user = _auth.currentUser;
    if (user == null) return;
    String cleanId = note['date'].toString().replaceAll(RegExp(r'[^0-9]'), '');
    await _firestore.collection('notes').doc("${user.uid}_$cleanId").set({
      'title': note['title'],
      'content': note['content'],
      'date': note['date'].toString(),
      'color': note['color'],
      'folder_id': null, 
      'user_id': user.uid,
      'synced_at': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> restoreNotes(Function(String) onProgress) async {
    final user = _auth.currentUser;
    if (user == null) return;
    final snapshot = await _firestore.collection('notes').where('user_id', isEqualTo: user.uid).get();
    final localNotes = await DatabaseHelper.instance.readNotes(null);
    Set<String> existingDates = localNotes.map((n) => n['date'].toString()).toSet();
    int count = 0;
    for (var doc in snapshot.docs) {
      final data = doc.data();
      String cloudDate = data['date'].toString();
      if (!existingDates.contains(cloudDate)) {
        await DatabaseHelper.instance.createNote({
          'title': data['title'],
          'content': data['content'],
          'date': cloudDate,
          'color': data['color'],
          'folder_id': null, 
        });
        count++;
      }
    }
    onProgress(count > 0 ? "Synced $count new memories." : "Everything is up to date.");
  }

  static Future<void> deleteNote(Map<String, dynamic> note) async {
    final user = _auth.currentUser;
    if (user == null) return;
    String cleanId = note['date'].toString().replaceAll(RegExp(r'[^0-9]'), '');
    await _firestore.collection('notes').doc("${user.uid}_$cleanId").delete();
  }
}

// --- DATABASE ENGINE ---
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('neonotes_v11.db'); 
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);
    return await openDatabase(path, version: 1, onCreate: (db, version) async {
      await db.execute('CREATE TABLE notes (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, content TEXT, date TEXT, color INTEGER, folder_id INTEGER)');
      await db.execute('CREATE TABLE folders (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT)');
      await db.insert('folders', {'name': 'Personal'});
    });
  }

  Future<int> createNote(Map<String, dynamic> note) async {
    final db = await instance.database;
    return await db.insert('notes', note);
  }

  Future<List<Map<String, dynamic>>> readNotes(int? folderId) async {
    final db = await instance.database;
    String whereClause = folderId == null ? '' : 'WHERE folder_id = $folderId';
    return await db.rawQuery('SELECT * FROM notes $whereClause ORDER BY date DESC');
  }

  Future<int> updateNote(Map<String, dynamic> note) async {
    final db = await instance.database;
    return db.update('notes', note, where: 'id = ?', whereArgs: [note['id']]);
  }

  Future<int> deleteNote(int id) async {
    final db = await instance.database;
    return await db.delete('notes', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getFolders() async => (await instance.database).query('folders');
  Future<int> createFolder(String name) async => (await instance.database).insert('folders', {'name': name});

  Future<void> deleteFolder(int id) async {
    final db = await instance.database;
    await db.rawUpdate('UPDATE notes SET folder_id = NULL WHERE folder_id = ?', [id]);
    await db.delete('folders', where: 'id = ?', whereArgs: [id]);
  }
}

// --- NEW: LOGIN SCREEN (The Gatekeeper) ---
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    bool isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark 
              ? [const Color(0xFF101010), const Color(0xFF2C2C2C)] 
              : [const Color(0xFF6C63FF), const Color(0xFF4B43D8)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          )
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_sync_rounded, size: 100, color: Colors.white),
            const SizedBox(height: 20),
            const Text("NeoNotes", style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Text("Your thoughts, synced forever.", style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 16)),
            const SizedBox(height: 60),
            
            // Google Button
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: ElevatedButton.icon(
                icon: const Icon(Icons.login),
                label: const Text("Sign In with Google"),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  minimumSize: const Size(double.infinity, 55),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                ),
                onPressed: () async {
                  await CloudHelper.signInWithGoogle();
                  // The StreamBuilder in main() will automatically detect the login 
                  // and switch to HomeScreen. No navigation needed here.
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- MAIN SCREEN ---
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Map<String, dynamic>> notes = [];
  List<Map<String, dynamic>> folders = [];
  User? currentUser;
  int? selectedFolderId;
  String selectedFolderName = "All Notes";
  TextEditingController searchController = TextEditingController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>(); 

  @override
  void initState() {
    super.initState();
    // Get user immediately since we know they are logged in
    currentUser = FirebaseAuth.instance.currentUser;
    
    // Auto Sync on Startup
    CloudHelper.restoreNotes((msg) {
       // Optional: Show snackbar silently or update UI
       refreshData();
    });

    // Notification Listener
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      if (message.notification != null) {
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(message.notification!.title ?? "Notification"),
            content: Text(message.notification!.body ?? ""),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text("OK"))],
          ),
        );
      }
    });

    refreshData();
  }

  Future refreshData() async {
    final allNotes = await DatabaseHelper.instance.readNotes(selectedFolderId);
    final f = await DatabaseHelper.instance.getFolders();
    
    List<Map<String, dynamic>> filtered = allNotes;
    if (searchController.text.isNotEmpty) {
      filtered = allNotes.where((n) => 
        n['title'].toString().toLowerCase().contains(searchController.text.toLowerCase()) || 
        n['content'].toString().toLowerCase().contains(searchController.text.toLowerCase())
      ).toList();
    }

    if (mounted) setState(() { notes = filtered; folders = f; });
  }

  void _confirmDeleteFolder(Map<String, dynamic> folder) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Folder?"),
        content: Text("Delete '${folder['name']}'? Notes inside will be moved to 'All Notes'."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () async {
              await DatabaseHelper.instance.deleteFolder(folder['id']);
              if (selectedFolderId == folder['id']) {
                setState(() { selectedFolderId = null; selectedFolderName = "All Notes"; });
              }
              if (mounted) Navigator.pop(context);
              refreshData();
            },
            child: const Text("Delete"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    bool isDark = Theme.of(context).brightness == Brightness.dark;
    
    return Scaffold(
      key: _scaffoldKey,
      drawer: Drawer(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 60, 20, 20),
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark 
                    ? [const Color(0xFF00E5FF).withOpacity(0.2), Colors.black] 
                    : [const Color(0xFF6C63FF), const Color(0xFF4B43D8)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 35,
                    backgroundColor: Colors.white.withOpacity(0.2),
                    backgroundImage: currentUser?.photoURL != null ? NetworkImage(currentUser!.photoURL!) : null,
                    child: currentUser?.photoURL == null ? const Icon(Icons.person, size: 40, color: Colors.white) : null,
                  ),
                  const SizedBox(height: 15),
                  Text(currentUser?.displayName ?? "User", style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                  Text(currentUser?.email ?? "", style: TextStyle(color: Colors.white.withOpacity(0.7))),
                ],
              ),
            ),
            
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: ValueListenableBuilder<ThemeMode>(
                valueListenable: themeNotifier,
                builder: (_, mode, __) {
                  return SwitchListTile(
                    activeThumbColor: const Color(0xFF00E5FF),
                    title: const Text("Futuristic Mode", style: TextStyle(fontWeight: FontWeight.bold)),
                    secondary: Icon(Icons.nightlight_round, color: isDark ? const Color(0xFF00E5FF) : Colors.grey),
                    value: mode == ThemeMode.dark,
                    onChanged: (val) {
                      themeNotifier.value = val ? ThemeMode.dark : ThemeMode.light;
                      Navigator.pop(context); 
                    },
                  );
                },
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.dashboard_outlined),
              title: const Text("All Notes"),
              onTap: () { setState(() { selectedFolderId = null; selectedFolderName = "All Notes"; }); Navigator.pop(context); refreshData(); },
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: folders.length,
                itemBuilder: (_, i) => ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: Text(folders[i]['name']),
                  onTap: () { setState(() { selectedFolderId = folders[i]['id']; selectedFolderName = folders[i]['name']; }); Navigator.pop(context); refreshData(); },
                  trailing: IconButton(
                    icon: Icon(Icons.delete_outline, color: Colors.grey.withOpacity(0.5), size: 20),
                    onPressed: () => _confirmDeleteFolder(folders[i]),
                  ),
                ),
              ),
            ),
             ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text("New Folder"),
              onTap: () { Navigator.pop(context); _addFolderDialog(); },
            ),
            
            // --- SIGN OUT ---
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout, color: Colors.redAccent),
              title: const Text("Sign Out"),
              onTap: () { 
                Navigator.pop(context); 
                CloudHelper.signOut(); 
                // StreamBuilder in main() handles the redirect to LoginScreen
              },
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),

      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => _scaffoldKey.currentState?.openDrawer(),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10)],
                      ),
                      child: Icon(Icons.menu_rounded, color: isDark ? Colors.white : Colors.black),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Container(
                      height: 50,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10)],
                      ),
                      child: TextField(
                        controller: searchController,
                        onChanged: (_) => refreshData(),
                        decoration: InputDecoration(
                          hintText: "Search $selectedFolderName...",
                          hintStyle: TextStyle(color: Colors.grey.withOpacity(0.5)),
                          prefixIcon: Icon(Icons.search, color: Colors.grey.withOpacity(0.5)),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  
                  // --- SYNC BUTTON ---
                  GestureDetector(
                    onTap: () => CloudHelper.restoreNotes((msg) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                      refreshData();
                    }),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF00E5FF).withOpacity(0.1) : const Color(0xFF6C63FF).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(Icons.cloud_sync_outlined, color: isDark ? const Color(0xFF00E5FF) : const Color(0xFF6C63FF)),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: notes.isEmpty
                  ? Center(child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.dashboard_customize_outlined, size: 80, color: Colors.grey.withOpacity(0.2)),
                        const SizedBox(height: 10),
                        Text("No notes found", style: TextStyle(color: Colors.grey.withOpacity(0.5))),
                      ],
                    ))
                  : MasonryGridView.count(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      crossAxisCount: 2,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      itemCount: notes.length,
                      itemBuilder: (context, index) {
                        final note = notes[index];
                        Color bg = Color(note['color']);
                        bool isWhite = bg == Colors.white;
                        
                        return GestureDetector(
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => NoteEditScreen(note: note)));
                            refreshData();
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: bg,
                              borderRadius: BorderRadius.circular(24),
                              border: isWhite ? Border.all(color: Colors.grey.withOpacity(0.15)) : null,
                              boxShadow: [
                                BoxShadow(color: bg.withOpacity(0.4), blurRadius: 15, offset: const Offset(0, 8)),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(note['title'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: Colors.black87, height: 1.2)),
                                const SizedBox(height: 10),
                                Text(note['content'], maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.black87.withOpacity(0.7), fontSize: 14)),
                                const SizedBox(height: 15),
                                Row(
                                  children: [
                                    Icon(Icons.access_time_rounded, size: 12, color: Colors.black87.withOpacity(0.3)),
                                    const SizedBox(width: 4),
                                    Text(
                                      note['date'].toString().split('T')[0],
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black87.withOpacity(0.3)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => NoteEditScreen(initialFolderId: selectedFolderId)));
          refreshData();
        },
        backgroundColor: isDark ? const Color(0xFF00E5FF) : const Color(0xFF6C63FF),
        foregroundColor: isDark ? Colors.black : Colors.white,
        elevation: 10,
        icon: const Icon(Icons.add_rounded),
        label: const Text("New Note", style: TextStyle(fontWeight: FontWeight.bold)),
      ),
    );
  }

  void _addFolderDialog() {
    TextEditingController c = TextEditingController();
    showDialog(context: context, builder: (_) => AlertDialog(
      title: const Text("Create Folder"),
      content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: "Folder Name")),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
        ElevatedButton(onPressed: () async { await DatabaseHelper.instance.createFolder(c.text); if(mounted)Navigator.pop(context); refreshData(); }, child: const Text("Create")),
      ],
    ));
  }
}

class NoteEditScreen extends StatefulWidget {
  final Map<String, dynamic>? note;
  final int? initialFolderId;
  const NoteEditScreen({super.key, this.note, this.initialFolderId});
  @override
  State<NoteEditScreen> createState() => _NoteEditScreenState();
}

class _NoteEditScreenState extends State<NoteEditScreen> {
  late TextEditingController _title;
  late TextEditingController _content;
  int _color = Colors.white.value;
  int? _folderId;
  List<Map<String, dynamic>> folders = [];

  final List<Color> colors = [
    Colors.white,
    const Color(0xFFffab91), 
    const Color(0xFFe6ee9c), 
    const Color(0xFF80deea), 
    const Color(0xFFcfd8dc), 
    const Color(0xFFf48fb1), 
    const Color.fromARGB(255, 79, 79, 79), 
    const Color.fromARGB(255, 181, 154, 232), 
  ];

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.note?['title'] ?? '');
    _content = TextEditingController(text: widget.note?['content'] ?? '');
    _color = widget.note?['color'] ?? Colors.white.value;
    _folderId = widget.note?['folder_id'] ?? widget.initialFolderId;
    _loadFolders();
  }

  Future _loadFolders() async {
    final f = await DatabaseHelper.instance.getFolders();
    setState(() => folders = f);
  }

  Future _save() async {
    if (_title.text.trim().isEmpty && _content.text.trim().isEmpty) return;
    final note = {
      'title': _title.text.trim(),
      'content': _content.text.trim(),
      'date': widget.note?['date'] ?? DateTime.now().toIso8601String(),
      'color': _color,
      'folder_id': _folderId,
    };
    if (widget.note != null) {
      note['id'] = widget.note!['id'];
      await DatabaseHelper.instance.updateNote(note);
    } else {
      await DatabaseHelper.instance.createNote(note);
    }
    CloudHelper.uploadNote(note);
  }

  void _showSettings() {
    showModalBottomSheet(
      context: context, 
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        margin: const EdgeInsets.all(20),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Color", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const SizedBox(height: 12),
            SizedBox(height: 60, child: ListView.builder(
              scrollDirection: Axis.horizontal, 
              itemCount: colors.length,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => setState(() { _color = colors[i].value; Navigator.pop(context); }),
                child: Container(
                  width: 50, margin: const EdgeInsets.only(right: 15),
                  decoration: BoxDecoration(
                    color: colors[i], 
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.grey.shade300),
                    boxShadow: [if(_color == colors[i].value) BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 5)]
                  ),
                  child: _color == colors[i].value ? const Icon(Icons.check, color: Colors.black54) : null,
                ),
              )
            )),
            
            const SizedBox(height: 24),
            const Text("Move to Folder", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10, runSpacing: 10,
              children: [
                ChoiceChip(
                  label: const Text("None"),
                  selected: _folderId == null,
                  onSelected: (v) { setState(() => _folderId = null); Navigator.pop(context); }
                ),
                ...folders.map((f) => ChoiceChip(
                  label: Text(f['name']),
                  selected: _folderId == f['id'],
                  selectedColor: const Color(0xFF6C63FF).withOpacity(0.2),
                  onSelected: (v) { setState(() => _folderId = f['id']); Navigator.pop(context); }
                ))
              ],
            )
          ],
        ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    Color bg = Color(_color);
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.5), shape: BoxShape.circle),
            child: const Icon(Icons.arrow_back, color: Colors.black87),
          ),
          onPressed: () { _save(); Navigator.pop(context); },
        ),
        actions: [
          IconButton(
            icon: Container(
               padding: const EdgeInsets.all(8),
               decoration: BoxDecoration(color: Colors.white.withOpacity(0.5), shape: BoxShape.circle),
               child: const Icon(Icons.palette_rounded, color: Colors.black87)
            ),
            onPressed: _showSettings,
          ),
          if (widget.note != null)
            IconButton(
              icon: Container(
                 padding: const EdgeInsets.all(8),
                 decoration: BoxDecoration(color: Colors.red.withOpacity(0.1), shape: BoxShape.circle),
                 child: const Icon(Icons.delete_rounded, color: Colors.red)
              ),
              onPressed: () async {
                 await DatabaseHelper.instance.deleteNote(widget.note!['id']);
                 await CloudHelper.deleteNote(widget.note!);
                 if(mounted) Navigator.pop(context);
              },
            ),
          const SizedBox(width: 10),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            TextField(
              controller: _title,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: Colors.black87),
              decoration: const InputDecoration(hintText: "Title", border: InputBorder.none, hintStyle: TextStyle(color: Colors.black26)),
            ),
            Expanded(
              child: TextField(
                controller: _content,
                style: const TextStyle(fontSize: 18, height: 1.6, color: Colors.black87),
                maxLines: null,
                expands: true,
                decoration: const InputDecoration(hintText: "Start typing...", border: InputBorder.none, hintStyle: TextStyle(color: Colors.black26)),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.black87,
        child: const Icon(Icons.check, color: Colors.white),
        onPressed: () { _save(); Navigator.pop(context); },
      ),
    );
  }
}