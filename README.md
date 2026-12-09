# Julekalenderløbet

En lille app til julekalenderløbet: løb alle distancer fra 1 til 24 km i december, i den rækkefølge du vil, og kryds dem af undervejs.

- Ring og kilometerbjælke viser, hvor langt du er.
- Gennemsnittet regnes som resterende km delt med resterende ture (én tur om dagen).
- Seks niveauer fra 🍪 Pebernød til 👑 Julelegende.
- Virker uden net, og afkrydsningerne gemmes på telefonen.

## Læg den på telefonen

Åbn siden fra GitHub Pages og vælg:

- **iPhone (Safari):** Del → Føj til hjemmeskærm
- **Android (Chrome):** Menu → Installer app

## Filer

- `index.html`: hele appen
- `manifest.webmanifest`: navn, farver og ikoner til installation
- `sw.js`: gemmer appen til brug uden net
- `icons/`: app-ikoner
- `supabase.sql`: tabel og regler til den fælles rangliste under "Alle" (køres én gang i Supabase)

Den tidligere version ligger på branchen `legacy-chatgpt`.
