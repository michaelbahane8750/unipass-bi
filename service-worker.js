/* ╔══════════════════════════════════════════════════════════════╗
   ║               SERVICE WORKER — UniPass BI                   ║
   ║                                                             ║
   ║  C'est quoi un Service Worker ?                             ║
   ║  Imagine un assistant invisible qui tourne EN ARRIÈRE-PLAN  ║
   ║  dans le navigateur, même quand la page est fermée.         ║
   ║                                                             ║
   ║  Il fait 2 choses principales :                             ║
   ║  1. Il télécharge et garde en mémoire (cache) tous les      ║
   ║     fichiers importants de l'app lors du 1er chargement.    ║
   ║  2. Quand tu n'as plus internet, il sert les fichiers        ║
   ║     depuis ce cache → l'app fonctionne quand même !         ║
   ║                                                             ║
   ║  Stratégie utilisée : Cache First                           ║
   ║  → D'abord chercher dans le cache,                          ║
   ║  → Si pas trouvé, aller chercher sur internet.              ║
   ╚══════════════════════════════════════════════════════════════╝ */


/* ──────────────────────────────────────────────────────────────
   CONFIGURATION
   On donne un nom au cache (comme le nom d'une boîte de rangement).
   Si on change ce nom → l'ancien cache est supprimé → mise à jour.
────────────────────────────────────────────────────────────── */
var NOM_CACHE   = "unipass-cache-v1";
var NOM_OFFLINE = "unipass-offline-v1";

/* Liste de tous les fichiers à mettre en cache lors de l'installation.
   Ces fichiers seront disponibles même sans internet. */
var FICHIERS_A_CACHER = [

  /* L'application principale */
  "./index.html",
  "./manifest.json",

  /* TailwindCSS — le style de l'interface */
  "https://cdn.tailwindcss.com",

  /* Supabase JS — pour se connecter à la base de données */
  "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2",

  /* QRCode.js — pour générer les QR codes étudiants */
  "https://cdn.jsdelivr.net/npm/qrcodejs@1.0.0/qrcode.min.js",

  /* Html5-QRCode — pour scanner les QR codes avec la caméra */
  "https://unpkg.com/html5-qrcode@2.3.8/html5-qrcode.min.js"
];


/* ──────────────────────────────────────────────────────────────
   ÉVÉNEMENT : install
   Se déclenche UNE SEULE FOIS quand le Service Worker
   est installé pour la première fois.
   C'est ici qu'on remplit la boîte de rangement (cache).
────────────────────────────────────────────────────────────── */
self.addEventListener("install", function(event) {
  console.log("[SW] Installation du Service Worker...");

  /* waitUntil = "attends que cette opération soit terminée avant de continuer" */
  event.waitUntil(

    /* caches.open("nom") = ouvrir ou créer la boîte de rangement */
    caches.open(NOM_CACHE).then(function(cache) {
      console.log("[SW] Mise en cache des fichiers...");

      /* addAll = télécharger et stocker TOUS les fichiers de la liste.
         Si un seul échoue, tout l'install échoue → on continue quand même */
      return cache.addAll(FICHIERS_A_CACHER).catch(function(err) {
        /* Certains CDN bloquent le cache (CORS) → on ignore l'erreur */
        console.warn("[SW] Certains fichiers CDN non mis en cache (normal) :", err.message);
      });
    })
  );

  /* skipWaiting = activer immédiatement sans attendre la fermeture des anciens onglets */
  self.skipWaiting();
});


/* ──────────────────────────────────────────────────────────────
   ÉVÉNEMENT : activate
   Se déclenche quand le nouveau Service Worker devient actif.
   C'est ici qu'on supprime les ANCIENS caches (ménage).
────────────────────────────────────────────────────────────── */
self.addEventListener("activate", function(event) {
  console.log("[SW] Activation du Service Worker...");

  event.waitUntil(

    /* caches.keys() = liste le nom de toutes les boîtes de rangement */
    caches.keys().then(function(nomsCaches) {
      return Promise.all(

        /* Pour chaque boîte existante... */
        nomsCaches.map(function(nom) {

          /* Si ce n'est PAS notre boîte actuelle → la supprimer (vieux cache) */
          if (nom !== NOM_CACHE && nom !== NOM_OFFLINE) {
            console.log("[SW] Suppression ancien cache :", nom);
            return caches.delete(nom);
          }
        })
      );
    })
  );

  /* clients.claim() = prendre le contrôle de tous les onglets ouverts immédiatement */
  self.clients.claim();
});


/* ──────────────────────────────────────────────────────────────
   ÉVÉNEMENT : fetch
   Se déclenche à CHAQUE requête réseau de l'application
   (chargement de page, images, scripts, appels API...).

   Stratégie :
   1. D'abord chercher dans le cache → réponse instantanée
   2. En parallèle, essayer de récupérer sur internet → mise à jour
   3. Si pas de cache ET pas d'internet → page offline générique
────────────────────────────────────────────────────────────── */
self.addEventListener("fetch", function(event) {
  var url = event.request.url;

  /* ── Ne pas intercepter les requêtes Supabase (API) ──
     Les appels à la base de données doivent toujours aller sur internet.
     On ne les met jamais en cache car les données changent souvent. */
  if (url.includes("supabase.co")) {
    return; /* laisser passer sans interception */
  }

  /* ── Ne pas intercepter les requêtes d'extension Chrome ── */
  if (url.startsWith("chrome-extension://")) {
    return;
  }

  /* ── Stratégie Cache First pour tout le reste ── */
  event.respondWith(

    caches.match(event.request).then(function(reponseCache) {

      /* Si trouvé dans le cache → retourner directement */
      if (reponseCache) {
        console.log("[SW] Depuis cache :", url.split("/").pop());
        return reponseCache;
      }

      /* Sinon → aller chercher sur internet */
      return fetch(event.request).then(function(reponseReseau) {

        /* Si la réponse est valide → la mettre en cache pour la prochaine fois */
        if (reponseReseau && reponseReseau.status === 200 && reponseReseau.type === "basic") {
          var copie = reponseReseau.clone(); /* clone car on ne peut lire qu'une fois */
          caches.open(NOM_CACHE).then(function(cache) {
            cache.put(event.request, copie);
          });
        }

        return reponseReseau;

      }).catch(function() {

        /* ── Offline ET pas en cache ──
           Si c'est une navigation (ouverture de page) → servir index.html en cache */
        if (event.request.mode === "navigate") {
          console.log("[SW] Offline → servir index.html depuis cache");
          return caches.match("./index.html");
        }

        /* Pour les autres ressources manquantes → rien (erreur silencieuse) */
        return new Response("", { status: 408, statusText: "Offline" });
      });
    })
  );
});


/* ──────────────────────────────────────────────────────────────
   ÉVÉNEMENT : message
   Permet à index.html d'envoyer des messages au Service Worker.
   Exemple : forcer une mise à jour du cache.
────────────────────────────────────────────────────────────── */
self.addEventListener("message", function(event) {
  if (event.data === "SKIP_WAITING") {
    self.skipWaiting();
  }
});
