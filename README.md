# MyMemory Ask Your Notes

Keep-style notes with folders, plus **Orbi AI**, an agent that answers from your notes,
opens them, moves them into folders and saves new ones.

## Stack
- Local DB + search: `sqflite` with FTS5 (notes are split into chunks on save)
- Backup/restore: Google Drive `appDataFolder` (`google_sign_in` + `googleapis`), one JSON file per note
- AI (user's own accounts, no cost to you): OpenRouter PKCE (`openrouter/free`), Gemini BYOK
  (`gemini-2.5-flash-lite`), OS built-in AI (`flutter_edge_ai_builtin_ai`)
- State: Riverpod

## One-time setup for Google sign-in / Drive
1. Google Cloud Console: enable the **Google Drive API**.
2. OAuth consent screen: add scope `.../auth/drive.appdata`.
3. Create an **Android** OAuth client (package `com.mymemory.my_memory_ask_your_notes`, your SHA-1)
   and a **Web** OAuth client.
4. Run with the Web client id:
   `flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id>.apps.googleusercontent.com`

## OpenRouter
Callback is `mymemory://openrouter-callback` (registered in AndroidManifest). No setup needed.
