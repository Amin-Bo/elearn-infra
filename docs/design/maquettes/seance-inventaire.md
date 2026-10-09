# Inventaire de la maquette « Screens Seance »

Source : `Screens Seance.dc.html` (composant dc, 1 template + 1 `DCLogic`).
Aucune modification de la source. Textes recopiés tels quels depuis l'objet `S` (clés `fr` et `ar`).

## 0. Vue d'ensemble du composant

### Props
| Prop | Valeurs | Défaut |
|---|---|---|
| `screen` | agenda, plan, notif, prejoin, waiting, lobby, live, attendance, summary, ended | agenda |
| `variant` | prof, eleve, primaire, parent, share, weak, chat, people, confirm, early | prof |
| `lang` | fr, ar | fr |
| `desktop` | booléen | false |
| `go` | `(action: string) => void` | - |
| `$preview` | 360 x 740 | - |

Écrans réels : 10 valeurs de `screen`. `agendaDesk` est dérivé (`agenda` + `desktop` + rôle prof). Il n'existe **aucun écran `flash`** : `flash()` est la fonction interne qui affiche un toast de confirmation (voir section Toast). Aucun écran quiz éclair ni tableau blanc dans cette maquette.

### Mapping variante -> rôle
- `prof`, `share`, `people`, `confirm` -> rôle **prof** (`isProf`).
- `parent` -> rôle **parent**.
- `primaire` -> mode **enfant** (`kidMode`), rôle élève pour les données (`role = eleve`), fond `#FFF8EC`.
- `eleve`, `weak`, `chat`, `early` -> rôle **élève** (les variantes `weak`, `chat`, `early`, `share` sont des états forcés).
- Variantes-états : `share` (partage actif côté prof), `weak` (réseau faible), `chat` (feuille chat ouverte), `people` (feuille participants ouverte), `confirm` (dialogue de fin ouvert), `early` (prejoin avant démarrage du prof).

### Actions de navigation émises vers l'hôte (`go`)
`back`, `plan`, `prejoin`, `join`, `start`, `end`, `attendance`, `agenda`, `leave`, `lobby`. Le composant n'a pas de routeur : il émet seulement `props.go(clé)`.

### Chrome commun
- Direction : `dir` rtl pour `ar`, `ltr` pour `fr`. Polices : Space Grotesk (titres/chiffres), Funnel Sans, Readex Pro (arabe).
- Fond de page : `#17171B` en live, `#FFF8EC` en mode enfant, sinon `#F4F2EE`.
- Barre haute (`s.bar`) : affichée pour `plan`, `prejoin`, `lobby`, `attendance`, `waiting`. Bouton retour rond 44 px (icône `back`, `aria-label` = « Retour » / « رجوع », emit `back`) + titre. Titres : plan = « Planifier une séance » / « برمجة حصّة » ; lobby = « Démarrer la séance » / « بدء الحصّة » ; prejoin, attendance, waiting = vide.
- Navigation latérale desktop (`sideNav` = desktop et pas live) : 248 px, logo « eLearn » (point `#DA6A6C`, forcé en ltr), 3 entrées : `navG` « Mes groupes » / « مجموعاتي » (icône `users`), `navA` « Agenda » / « الجدول » (`calendar`, actif), `navP` « Profil » / « الملف الشخصي » (`user`). Les `go` des entrées sont des no-op. Pas de bottom-nav mobile dans cette maquette.
- Calques globaux : feuille chat, feuille participants, dialogue de fin, toast (voir section « Calques »).

### Icônes Lucide (noms utilisés par `e-ic`)
back, plus, video, video-off, clock, message-square, message-circle, map-pin, bell, bell-ring, bell (ended), gauge, mic, mic-off, wifi, wifi-low, users, check, circle-check, notebook, headphones, screen-share, hand, smile-plus, phone-off, sparkles, send, clipboard-check, file-text, calendar, calendar-check, notebook-pen, download, chev, chevb, x, user. (Noms du composant `e-ic` : `back`, `chev`, `chevb`, `plan`... voir ci-dessous ; correspondance Lucide supposée : back = arrow-left/chevron, chev/chevb = chevron droite/gauche.)

---

## 1. Écran `agenda` (mobile ; et desktop pour non-prof)

**But** : liste des séances du jour selon le rôle, avec point d'entrée vers rejoindre/démarrer/planifier.

### Structure (haut en bas)
1. En-tête : sous-titre (salutation) + `h1` « Agenda » / « الجدول ». À droite, **prof seulement** : bouton noir pilule icône `plus` + `planShort` (« Séance » / « حصّة ») -> emit `plan`.
2. **Parent seulement** : onglets enfants (`role=tablist`) : pilules avec pastille emoji (👧 Yasmine, 👦 Adam ; AR : ياسمين، آدم). Sélection active : fond blanc + anneau `#19779E`. État `kid` (0/1) local ; ne change pas les données affichées.
3. Bande semaine (7 colonnes, toujours `dir=ltr`) : nom du jour, numéro (6 à 12), point d'indicateur. Jour actif = index 1 (mardi 7), fond `#202024`. Points : `[1,1,1,1,0,1,0]` (jours avec séances ; point `#E0CA90` si actif, `#19779E` sinon, transparent si pas de séance). `pick` est un no-op.
4. **Mode enfant** (`primaire`) : carte rouge clair « Ça commence ! » (pastille LIVE blanche sur `#A8383B`), emoji 🔢, « Maths », « avec Mme Hela », gros bouton vert-bleu « 🎥 Entrer dans la classe » (emit `prejoin`) ; carte verte 📖 « Arabe » + « Samedi à 9 h ». Pas de liste.
5. **Mode liste** (tout sauf enfant) : une ligne par séance : colonne heures (début gras, fin grise, `bdi ltr`), carte blanche avec barre colorée de matière (6 px), nom, ligne mode (icône + « En ligne » / « عن بعد » ou lieu), badge LIVE, badge statut, bouton CTA, texte « bientôt ».
6. **Parent seulement** : carte « Présence de Yasmine en octobre » / « حضور ياسمين في أكتوبر », ratio « 8/9 » (vert `#1F5A3A`, valeur en dur), barre de 9 segments (vert `#2D7B54`, un rouge `#A8383B` à l'index 4), historique de 3 lignes (nom, date, badge Présent/En retard/Absent), bouton « Prévenir d’une absence » / « الإعلام بغياب » (icône `message-square`, **sans handler**).

### Textes
| Clé | FR | AR |
|---|---|---|
| agenda | Agenda | الجدول |
| planShort | Séance | حصّة |
| subProf | Bonjour Sami | مرحبًا سامي |
| subEleve | Bonjour Rania | مرحبًا رانية |
| subParent | Bonjour Salma | مرحبًا سلمى |
| subKid | Salut Adam ! | أهلًا آدم! |
| days | Lun, Mar, Mer, Jeu, Ven, Sam, Dim | إث, ثل, أر, خم, جم, سب, أح |
| live | En direct | مباشر |
| nowLbl | Maintenant | الآن |
| liveNow | Ça commence ! | بدأت الحصّة! |
| online | En ligne | عن بعد |
| place | En présentiel | حضوري |
| placeName | Présentiel · Sfax, rue Habib Thameur | حضوري · صفاقس، نهج الحبيب ثامر |
| start | Démarrer la séance | بدء الحصّة |
| join | Rejoindre | انضمام |
| soon(m) | Commence dans {m} min | تبدأ بعد {m} دقيقة |
| done | Terminée | انتهت |
| present / absent / late / excused | Présent(e) / Absent(e) / En retard / Excusé(e) | حاضر(ة) / غائب(ة) / متأخّر(ة) / غياب مبرَّر |
| kidMaths / kidProf / kidJoin | Maths / avec Mme Hela / Entrer dans la classe | رياضيات / مع الأستاذة هالة / ادخل إلى القسم |
| kidArabe / kidArabeWhen | Arabe / Samedi à 9 h | عربية / السبت على الساعة 9 |
| presenceMonth | Présence de Yasmine en octobre | حضور ياسمين في أكتوبر |
| excuse | Prévenir d’une absence | الإعلام بغياب |

### Données d'exemple (`sess`, tuple [nom, début, fin, kind, couleur])
- prof : `Maths 9e · Groupe A` 18:00-19:30 live `#19779E` ; `Physique Bac · Sc. exp.` 20:00-21:30 later `#088488`.
  AR : `رياضيات 9 · المجموعة أ`, `فيزياء باكالوريا · علوم تجريبية`.
- eleve : `Physique 2e · Sciences` 18:00-19:30 live `#088488` ; `Anglais 2e` 20:00-21:00 later `#DA6A6C`.
  AR : `فيزياء 2 ثانوي · علوم`, `إنجليزية 2 ثانوي`.
- parent : `Maths 7e · Groupe B` 15:00-16:00 done `#DA6A6C` ; `Arabe 7e` 17:00-18:00 later `#2D7B54` (mode présentiel, icône `map-pin`, lieu `placeName`).
  AR : `رياضيات 7 · المجموعة ب`, `عربية 7 أساسي`.
- hist (parent) : `Maths 7e · Groupe B` « Mar. 30 sept. » (0 présent) ; `Arabe 7e` « Sam. 27 sept. » (0) ; `Maths 7e · Groupe B` « Mer. 24 sept. » (2 absent).
  AR : « الثلاثاء 30 سبتمبر », « السبت 27 سبتمبر », « الأربعاء 24 سبتمبر ».

Modèle supposé d'une séance : `{ name: string, start: 'HH:mm', end: 'HH:mm', kind: 'live'|'later'|'done'|'soon', color: hex (matière/groupe), mode: 'online'|'place', placeName?: string }`.

### Actions et transitions
- CTA : prof -> « Démarrer la séance » (fond `#A8383B`) emit `lobby`. Élève -> « Rejoindre » (fond `#202024`) emit `prejoin`. CTA uniquement si `kind === 'live'` et rôle non parent.
- Bouton `+ Séance` -> `plan`. Enfant : bouton -> `prejoin`.
- Onglets enfants : état local `kid`. Sélecteur de jour : no-op.

### États
- LIVE : carte avec anneau rouge 2 px, badge « Maintenant » (prof) ou « En direct » (élève/parent).
- `done` : badge « Présent(e) » vert (statut de présence de l'enfant, parent).
- `later` : aucun texte supplémentaire (le texte `soon` « Commence dans 12 min » est codé pour `kind === 'soon'` mais aucune donnée ne l'utilise ; le cas `soon` n'est donc jamais rendu).
- Vide / chargement / erreur : **non maquettés**.

### Icônes
plus, video (CTA), clock (soon), map-pin/video (mode), message-square.

### Desktop / mobile
Mobile : padding 16 px. Desktop non-prof : même écran, padding horizontal 32 px, largeur max 1080 px, barre latérale visible. Desktop prof : voir `agendaDesk`.

---

## 2. Écran `agendaDesk` (desktop, rôle prof uniquement)

**But** : vue semaine en grille horaire pour le prof.

### Structure
1. En-tête : « Semaine du 5 octobre » / « أسبوع 5 أكتوبر » + `h1` Agenda ; à droite : deux boutons ronds `prev` (icône `chevb`) et `next` (icône `chev`) (`aria-label` en anglais, **sans handler**), bouton noir `+ Planifier une séance` (emit `plan`).
2. Grille : colonne heures 56 px + 6 colonnes (Lun à Sam ; dimanche absent). En-têtes : nom + numéro 6..11 ; mardi surligné `#F2F7FA` texte `#19779E`.
3. Heures : 15:00, 16:00, 17:00, 18:00, 19:00, 20:00 (64 px par heure, hauteur colonne 384 px, lignes horaires en dégradé).
4. Blocs positionnés en absolu : `top = (heureDébut - 15) * 64 + 2`, `hauteur = durée * 64 - 4`.

### Données d'exemple
- Lun : `Maths 9e · Groupe A` 18:00–19:30.
- Mar : même séance en **LIVE** (fond `#A8383B`, texte blanc, « ● En direct » / « ● مباشر ») -> clic emit `lobby`.
- Mer : `Physique Bac · Sc. exp.` 16:00–17:30 (couleur AV[3]).
- Jeu : `Maths 9e · Groupe A` 18:00–19:30.
- Ven : vide.
- Sam : `Physique Bac · Sc. exp.` 15:00–16:30.

Incohérence : l'agenda mobile prof place Physique Bac à 20:00–21:30 alors que la grille desktop la place à 16:00 et 15:00 (données de démonstration différentes).

### États / particularités
Blocs non-live : clic no-op. Pas d'état vide explicite (colonne Ven vide = vide visuel). Pas de ligne « maintenant ». Le jour dimanche n'est pas affiché. Icônes : chevb, chev, plus.

---

## 3. Écran `plan` (planifier une séance, prof)

**But** : créer une séance (groupe, date, horaires, récurrence, lieu, rappel).

### Structure
Barre haute avec retour + titre « Planifier une séance ». Contenu max 560 px.
1. **Groupe** : pilules de choix (2 groupes : `Maths 9e · Groupe A`, `Physique Bac · Sc. exp.`), actif = fond `#104059` texte blanc.
2. **Date** : bande semaine 7 jours (mardi actif, comme l'agenda).
3. **Début / Fin** : deux champs lecture seule avec icône `clock` : `18:00` (anneau actif `#19779E`) et `19:30`. **Valeurs en dur, non éditables** (pas de sélecteur d'heure).
4. **Répétition** : contrôle segmenté « Une fois » / « Chaque semaine » ; si hebdo : texte d'aide.
5. **Lieu** : deux cartes (icône `video` « En ligne » + « Lien eLearn automatique » ; icône `map-pin` « En présentiel » + « Adresse envoyée aux parents »). Sélection = anneau `#19779E`.
6. **Rappel** : interrupteur (`role=switch`, icône `bell-ring`).
7. Bouton plein « Planifier ».

### Textes
| Clé | FR | AR |
|---|---|---|
| plan / planT | Planifier une séance | برمجة حصّة |
| group | Groupe | المجموعة |
| date | Date | التاريخ |
| from / to | Début / Fin | البداية / النهاية |
| repeat | Répétition | التكرار |
| once / weekly | Une fois / Chaque semaine | مرّة واحدة / كلّ أسبوع |
| weeklyHint | Tous les mardis jusqu’au 30 juin, hors vacances scolaires. | كلّ ثلاثاء حتى 30 جوان، باستثناء العطل المدرسية. |
| where | Lieu | المكان |
| online / onlineD | En ligne / Lien eLearn automatique | عن بعد / رابط eLearn تلقائي |
| place / placeD | En présentiel / Adresse envoyée aux parents | حضوري / يُرسل العنوان إلى الأولياء |
| remind | Rappel aux élèves et parents | تذكير للتلاميذ والأولياء |
| remindD | Notification 30 min avant, et au début | إشعار قبل 30 دقيقة، وعند البداية |
| planBtn | Planifier | برمجة |
| tPlanned (toast) | Séance planifiée, les élèves sont prévenus | تمّت برمجة الحصّة وإعلام التلاميذ |

### Données / état local
`pg` (0/1 groupe), `rep` ('o' | 'w', défaut 'w'), `mode` ('on' | 'pl', défaut 'on'), `remind` (défaut true). Aucune adresse saisie en présentiel (le texte indique qu'elle est « envoyée aux parents », source non maquettée). Pas de champ titre, durée, description.

### Actions
Retour -> `back`. « Planifier » -> toast `tPlanned` puis `go('agenda')` après 900 ms. Pas de validation ni d'erreur.

### États
Hint hebdo visible seulement si `rep === 'w'`. Interrupteur : piste verte `#2D7B54` / grise `#CFCAC1`, curseur inversé en RTL (`flip`). Pas d'état d'erreur/chargement.

### Icônes
back, clock, video, map-pin, bell-ring. Desktop : même écran centré à 560 px, barre latérale ajoutée.

---

## 4. Écran `notif` (notification push sur écran verrouillé, élève)

**But** : montrer la notification de rappel qui amène à la séance.

### Structure
Fond dégradé `#104059` -> `#08585A` -> `#254A38`. Date de verrouillage, grande heure **17:58** (en dur), carte de notification (e-pop) : icône app « e » + « eLearn » + « maintenant », titre, corps, deux faux boutons (« Rejoindre » avec icône `video`, « Plus tard »). Sous la carte : bandeau WhatsApp translucide.

### Textes
| Clé | FR | AR |
|---|---|---|
| lockDate | mardi 7 octobre | الثلاثاء 7 أكتوبر |
| now | maintenant | الآن |
| notifT | Maths 9e commence dans 2 min | رياضيات 9 تبدأ بعد دقيقتين |
| notifP | M. Ben Ali t’attend. Touche pour rejoindre. | الأستاذ بن علي في انتظارك. المس للانضمام. |
| joinShort | Rejoindre | انضمام |
| later | Plus tard | لاحقًا |
| WhatsApp | WhatsApp · M. Ben Ali | WhatsApp · الأستاذ بن علي |
| waProfP | Le lien de la séance est dans eLearn, à tout de suite | رابط الحصّة في eLearn، إلى اللقاء |

### Actions
Toute la carte est un bouton -> `prejoin`. Les deux « boutons » internes sont des spans (pas d'action distincte). Pas de barre latérale desktop en soi (écran mobile ; en desktop la nav latérale s'afficherait quand même, `sideNav` ne l'exclut que pour live).
Incohérences : « Maths 9e » alors que l'élève de la variante `eleve` a Physique 2e ; texte « dans 2 min » alors que l'heure verrouillée est 17:58 pour 18:00 (cohérent). Icônes : video.

---

## 5. Écran `prejoin` (pré-entrée / test matériel, élève ; aussi mode enfant)

**But** : régler micro, caméra, économie de données avant d'entrer.

### Structure
Barre haute avec retour (titre vide). Contenu max 560 px.
1. Titre : « Prêt(e) à rejoindre ? » (enfant : « Tu es prêt ? ») + ligne « Maths 9e · Groupe A · 18:00 – 19:30 ».
2. Zone aperçu 4/3 : caméra ON = motif rayé + texte « aperçu caméra » ; caméra OFF = avatar rond initiales **RT** (fond `#BAE7E1`). Boutons ronds 52 px micro et caméra en bas (rouge `#A8383B` si coupé, blanc si actif). Pastille en haut avec icône `mic` + 4 barres de niveau sonore (statiques).
3. Interrupteur « Économie de données » (icône `gauge`), activé par défaut.
4. Rangée d'avatars SB, AH, LM + « M. Ben Ali, Aziz et 7 autres sont là ».
5. Bouton principal.

### Textes
| Clé | FR | AR |
|---|---|---|
| prejoinT | Prêt(e) à rejoindre ? | مستعدّ(ة) للانضمام؟ |
| prejoinKid | Tu es prêt ? | هل أنت مستعدّ؟ |
| sessName | Maths 9e · Groupe A | رياضيات 9 · المجموعة أ |
| camPreview | aperçu caméra | معاينة الكاميرا |
| mic / cam | Micro / Caméra | الميكروفون / الكاميرا |
| saver | Économie de données | توفير البيانات |
| saverD | Vidéos des autres coupées, son et écran du prof gardés. Environ 4 fois moins de 4G. | تُقطع فيديوهات الآخرين ويبقى الصوت وشاشة الأستاذ. استهلاك 4G أقلّ بأربع مرّات تقريبًا. |
| alreadyIn | M. Ben Ali, Aziz et 7 autres sont là | الأستاذ بن علي وعزيز و7 آخرون هنا |
| joinNow | Rejoindre la séance | الانضمام إلى الحصّة |
| notStarted (variante early) | Entrer en salle d’attente | الدخول إلى قاعة الانتظار |

### Données / état
`mic` (défaut false), `cam` (défaut false), `saver` (défaut true). Micro et caméra **coupés par défaut** à l'entrée. L'état est partagé avec l'écran `live` côté élève (mêmes clés `mic`, `cam`).

### Actions
Retour -> `back`. Bouton principal -> `join` (même en variante `early`, seul le libellé change ; l'hôte doit router vers `waiting` ou `live`). Mode enfant : bouton fond `#088488` avec ombre épaisse.

### États
`early` : libellé « Entrer en salle d’attente ». Pas d'état d'erreur (permissions refusées, aucun périphérique) ni de chargement. Icônes : mic, mic-off, video, video-off, gauge. Même mise en page sur desktop (colonne 560 px).

---

## 6. Écran `waiting` (salle d'attente, élève)

**But** : attendre que le prof démarre.

### Structure
Barre haute retour (titre vide). Avatar « SB » 96 px avec halo, `h1`, paragraphe, compte à rebours (pilule), carte « En attendant » avec 3 conseils, bouton de simulation en bas.

### Textes
| Clé | FR | AR |
|---|---|---|
| waitT | Le prof va bientôt commencer | سيبدأ الأستاذ قريبًا |
| waitP | Tu es dans la salle d’attente. Tu entreras dès que M. Ben Ali démarre. | أنت في قاعة الانتظار. ستدخل بمجرّد أن يبدأ الأستاذ بن علي. |
| meanwhile | En attendant | في الأثناء |
| tips | Prépare ton cahier et un stylo (`notebook`) ; Mets des écouteurs si tu peux (`headphones`) ; Ton micro sera coupé en entrant (`mic-off`) | حضّر كرّاسك وقلمًا ; ضع سمّاعات إن أمكن ; سيكون ميكروفونك مغلقًا عند الدخول |
| simulateAdmit | Simuler : le prof démarre | محاكاة: الأستاذ يبدأ |

### Données
`countdown` mm:ss, état `wait` initial 134 s, décrémenté chaque seconde, **boucle à 134** à 0 (compte à rebours factice, sans lien avec l'heure de début réelle).

### Actions
Bouton « Simuler » -> `join` (c'est un élément de démonstration à remplacer par un événement serveur « prof a démarré »). Pas de bouton quitter autre que le retour.
États : un seul. Icônes : back, notebook, headphones, mic-off.

---

## 7. Écran `lobby` (démarrage de séance, prof)

**But** : vérifications avant démarrage et lancement.

### Structure
Barre haute (retour + « Démarrer la séance »). Carte blanche : pastille « Ma » (AR « ر »), nom de séance, « Aujourd’hui · 18:00 – 19:30 », bandeau vert (icône `users`) « 7 élèves attendent déjà ». Titre « Vérifications » + liste de 4 lignes (icône, libellé, valeur avec icône `circle-check` verte). Bloc « Support à partager » (miniature de page, nom du fichier, « PDF · 12 pages » **non traduit**, icône `check`). Bouton rouge « Démarrer maintenant » avec point blanc, puis texte d'aide.

### Textes
| Clé | FR | AR |
|---|---|---|
| lobbyT | Démarrer la séance | بدء الحصّة |
| gIni | Ma | ر |
| today | Aujourd’hui | اليوم |
| waiting(n) | {n} élèves attendent déjà (n = 7) | {n} تلاميذ في الانتظار |
| checklist | Vérifications | التحقّقات |
| checks FR | mic Micro OK ; video Caméra OK ; wifi Connexion Bonne ; users Salle d’attente Activée | |
| checks AR | mic الميكروفون جيّد ; video الكاميرا جيّدة ; wifi الاتّصال جيّد ; users قاعة الانتظار مفعّلة | |
| support | Support à partager | محتوى للمشاركة |
| supportName | Chap. 4 · Second degré.pdf | الفصل 4 · الدرجة الثانية.pdf |
| startNow | Démarrer maintenant | البدء الآن |
| startHint | Les élèves en attente entrent automatiquement. | يدخل التلاميذ المنتظرون تلقائيًا. |

### Actions / états
« Démarrer maintenant » -> `start`. Toutes les vérifications sont en succès (aucun état d'échec maquetté). Le support est présélectionné (coche) sans possibilité de changer. Icônes : users, mic, video, wifi, circle-check, check.
Remarque : le bandeau AR affiche « 7 تلاميذ في الانتظار » (pluriel unique).

---

## 8. Écran `live` (séance en direct)

**But** : salle de classe visio ; contenu différent selon rôle.

### Structure commune (haut en bas)
1. Barre d'état : pastille rouge avec point + chronomètre `m:ss` (état `sec` initial 1520 s = 25:20, incrémenté chaque seconde ; format `Math.floor(sec/60):ss`, donc dépasse 60 min sans heures), titre de séance (ellipsis), indicateur réseau (icône `wifi` verte « Bon » / « جيّدة » ; `wifi-low` jaune « Faible » / « ضعيفة », `title` « Réseau » / « الشبكة »).
2. Bandeau réseau faible (`role=status`, variante `weak`).
3. Bandeau partage d'écran vert (si `sharing`) avec libellé et, pour le prof, bouton « Arrêter ».
4. Zone contenu : grille (1 colonne mobile ; `minmax(0,1fr) 300px` desktop). Colonne principale : écran partagé (si `sharing`) = fenêtre de document factice + grille de tuiles. Colonne latérale : panneau participants (desktop prof seulement).
5. Réaction flottante (emoji 40 px, animation scale, bas gauche).
6. Barre de contrôles (fond `#111114`) + bouton rouge Quitter/Terminer.

### Contenu du document partagé (données factices, non traduites)
`chap4-second-degre.pdf · 5/12`, « Chapitre 4 · Équations du second degré », « ax² + bx + c = 0 », « Δ = b² − 4ac », « Si Δ > 0 : deux solutions réelles distinctes », « Exercice 3 : x² − 5x + 6 = 0 ». Forcé en `ltr`, jamais traduit. Mini-vignette PiP du prof (initiales SB) en bas-droite pour l'élève.

### Textes
| Clé | FR | AR |
|---|---|---|
| network / netGood / netWeak | Réseau / Bon / Faible | الشبكة / جيّدة / ضعيفة |
| weakMsg | Connexion faible : les vidéos sont coupées pour garder le son et l’écran du prof. | اتّصال ضعيف: أُوقفت الفيديوهات للحفاظ على الصوت وشاشة الأستاذ. |
| youShare | Vous partagez votre écran | أنت تشارك شاشتك |
| profShares | M. Ben Ali partage son écran | الأستاذ بن علي يشارك شاشته |
| stopShare | Arrêter | إيقاف |
| cMic / cCam / cShare / cPeople / cHand / cReact / cChat | Micro / Caméra / Partager / Élèves / Main / Réagir / Chat | ميكروفون / كاميرا / مشاركة / التلاميذ / يد / تفاعل / دردشة |
| end / leave | Terminer / Quitter | إنهاء / مغادرة |
| participants(n) | Participants ({n}) | المشاركون ({n}) |
| waitingRoom | Salle d’attente | قاعة الانتظار |
| admit | Faire entrer | إدخال |
| tShare (toast) | Partage d’écran lancé | بدأت مشاركة الشاشة |
| tHand / tHandDown (toast) | Main levée, le prof est prévenu / Main baissée | رفعت يدك، الأستاذ على علم / أنزلت يدك |
| tAdmitted(n) | {n} est entré | دخل {n} |
| tMuted | Tous les micros sont coupés | تمّ إغلاق كلّ الميكروفونات |
| Tuiles | « Moi » / « M. Ben Ali » ; AR « أنا » / « الأستاذ بن علي » | |

### Données
- Participants (`STU`, 12 noms) : FR Aziz Hammami, Lina Mansour, Youssef Karray, Nour Jaziri, Mehdi Sassi, Sarra Ayed, Ines Belhaj, Khalil Dridi, Omar Gharbi, Rayen Bouzid, Amira Sfaxi, Firas Laabidi. AR : عزيز الحمّامي، لينا منصور، يوسف كراي، نور الجزيري، مهدي ساسي، سارة عيّاد، إيناس بالحاج، خليل الدريدي، عمر الغربي، ريان بوزيد، أميرة الصفاقسي، فراس العبيدي.
- Tuile : `{ ini, name (prénom), bg, fg, mic: 'mic'|'mic-off', ring (anneau vert si parle), hand: bool, av: '48px' }`. Initiales : 2 premières lettres des mots (latin) ou 1re lettre (arabe).
- Compteur participants `n` = 11, 12 après admission. Le premier élève (Aziz) est « en train de parler » (anneau vert + micro actif) tant que `muted` est faux ; tous les autres micros sont coupés.
- Salle d'attente : `waitName = names[8]` (Omar Gharbi), un seul élève en attente, exclu de la liste jusqu'à l'admission.
- Nombre de tuiles : mobile 6 (4 si partage), desktop 9 (5 si partage). Colonnes : mobile 2, desktop 3 (5 si partage). Ratio : 1/1 mobile, 16/10 desktop, 4/3 si partage.
- Main levée : prof : élève index 2 (Youssef) levé par défaut ; élève : seulement sa propre main.

### Variante prof
- Barre de contrôles : Micro, Caméra (actifs, **sans action**), Partager, Élèves (mobile uniquement ; badge « 1 »), Chat (**sans badge**) + bouton rouge **Terminer** (icône `phone-off`) -> ouvre le dialogue de confirmation.
- Desktop : panneau latéral 300 px : liste des participants (avatar, nom, ✋, icône micro), bloc « Salle d’attente » avec nom + bouton « Faire entrer ».
- Partage : bouton `Partager` bascule `share` ; toast « Partage d’écran lancé » au démarrage ; bouton « Arrêter » dans le bandeau.
- Variante `share` : partage actif au chargement. Variante `people` : feuille participants ouverte. Variante `confirm` : dialogue ouvert. Variante `weak` : bandeau, avatars grisés (`#3A3A40`).

### Variante élève
- Partage d'écran **toujours actif par défaut** (`sharing = !isProf`) : l'écran partagé est le contenu principal avec la vignette du prof en PiP ; en cas de partage coupé, la tuile du prof réapparaît.
- Contrôles : Micro (toggle, icône `mic`/`mic-off`), Caméra (toggle, `video`/`video-off`), **Main** (toggle, toast), **Réagir** (cycle d'emojis 👍 👏 ❓ 🙌, e-pop de 40 px), Chat (badge « 3 ») + bouton **Quitter** (emit `leave`, sans confirmation). Pas de bouton de partage ni liste d'élèves.
- Le bouton de partage n'existe pas pour l'élève, bien que `shareCtl` soit défini.
- Tuiles : « Moi » (initiales RT), tuile du prof si pas de partage.
- Mode données économisées : état `saver` (prejoin) ; en live, seule la variante `weak` simule le comportement (vidéos coupées, avatars gris, message). Pas de lien dynamique entre `saver` et l'affichage.

### Feuille chat (calque, `chatOpen`)
Titre « Messages de la séance » / « رسائل الحصّة », bouton fermer (`x`), 3 messages, champ « Écrire un message… » / « اكتب رسالة… », bouton d'envoi (icône `send`, **sans handler**, champ non contrôlé). Messages FR : M. Ben Ali « Faites l’exercice 3, je vous laisse 5 min. » ; Aziz « Monsieur, Δ = 1 ? » ; M. Ben Ali « Exact, donc deux solutions. » AR : « أنجزوا التمرين 3، لديكم 5 دقائق. » ; عزيز « أستاذ، Δ = 1؟ » ; « صحيح، إذن حلّان. » Pas de bulles propres vs reçues (toutes alignées au début), pas d'horodatage. Clic sur le fond ferme (`stop` empêche la propagation).

### Feuille participants mobile prof (`peopleOpen`)
Titre `Participants (n)`, bouton « Tout couper » / « كتم الجميع » (icône `mic-off`) -> `muted` + toast « Tous les micros sont coupés ». Ligne jaune « Omar Gharbi · en salle d’attente » + bouton « Faire entrer » -> `admitted` + toast. Liste des participants avec icône micro ; si main levée : bouton « ✋ Donner la parole » / « إعطاء الكلمة » (**sans handler**). Clé `inWaiting` : « en salle d’attente » / « في قاعة الانتظار ».

### Dialogue de fin (prof, `confirmEnd`)
`alertdialog` : feuille basse mobile, modale centrée desktop (rayon 20 px, padding 24 px). Titre « Terminer la séance pour tous ? » / « إنهاء الحصّة للجميع؟ », texte « Les 11 élèves seront déconnectés. Vous pourrez vérifier la présence juste après. » / « سيُفصل التلاميذ الـ11. يمكنك التحقّق من الحضور مباشرة بعد ذلك. », boutons « Annuler » / « إلغاء » (ferme) et « Terminer » / « إنهاء » (emit `end`). Le nombre 11 est en dur dans le texte.

### États
LIVE (chronomètre), réseau bon/faible, partage on/off, main levée, micro on/off, réaction, toast. Pas d'état de reconnexion, d'erreur média, d'enregistrement ou de chargement.
Icônes : mic, mic-off, video, video-off, screen-share, users, hand, smile-plus, message-circle, phone-off, wifi, wifi-low, x, send.
Desktop : pas de barre latérale de navigation (masquée en live), panneau latéral prof, grille 3x3, dialogue centré. Mobile : 2 colonnes, feuilles basses.

---

## 9. Écran `attendance` (présence, prof)

**But** : valider/corriger la présence pré-remplie après la séance.

### Structure
Barre haute retour (titre vide). Contenu max 720 px.
1. Titre « Présence » + « Maths 9e · Groupe A · Aujourd’hui 18:00 ».
2. 4 compteurs : Présents, Retards, Absents, Excusés (fond/couleur par statut).
3. Bandeau info (icône `sparkles`) expliquant le pré-remplissage.
4. Liste de 12 élèves : avatar, nom, détail (« Connecté(e) à HH:mm » / « Pas connecté(e) » / « Absence signalée par le parent »), groupe radio de 3 boutons P / R / A (vert `#2D7B54`, ambre `#987018`, rouge `#A8383B`).
5. Interrupteur « Prévenir les parents des absents » (icône `send`) + détail « n parent(s) recevront une notification ».
6. Bouton « Enregistrer la présence ».

### Textes
| Clé | FR | AR |
|---|---|---|
| attT | Présence | الحضور |
| attAuto | Pré-remplie automatiquement : présent si connecté 10 min ou plus, en retard après 18:10. Vous pouvez corriger. | معبّأ تلقائيًا: حاضر إن اتّصل 10 دقائق أو أكثر، ومتأخّر بعد 18:10. يمكنك التصحيح. |
| aShort | P, R, A | ح, ت, غ |
| aLabels | Présent(e), En retard, Absent(e) | حاضر(ة), متأخّر(ة), غائب(ة) |
| statLabels | Présents, Retards, Absents, Excusés | حاضرون, متأخّرون, غائبون, مبرَّر |
| joinedAt(t) | Connecté(e) à {t} | اتّصل(ت) على {t} |
| never | Pas connecté(e) | لم يتّصل(ت) |
| excusedBy | Absence signalée par le parent | غياب أعلم به الوليّ |
| notifyParents | Prévenir les parents des absents | إعلام أولياء الغائبين |
| notifyDetail(n) | {n} parent(s) recevront une notification | سيتلقّى {n} وليّ إشعارًا |
| saveAtt (bouton) | Enregistrer la présence | حفظ الحضور |
| tSaved (toast) | Présence enregistrée | تمّ حفظ الحضور |

### Données
- `ATT0 = [0,0,0,0,0,0,0,1,0,0,2,3]` (0 présent, 1 retard, 2 absent, 3 excusé) pour les 12 élèves dans l'ordre de `STU`.
- `JOIN = ['17:58','18:00','17:59','18:01','18:00','18:02','17:57','18:14','18:03','18:00','','']` (heure de connexion ; vide = jamais connecté).
- Initiales + couleurs avatar cycliques (5 paires `AV`).
- Compteurs dérivés : 9 présents, 1 retard, 1 absent, 1 excusé. Le statut excusé (3) s'affiche comme « Absent » sélectionné (bouton A actif) avec détail « Absence signalée par le parent ». `notifyDetail` compte les absents (statut 2) uniquement, soit 1 par défaut.

### Actions
Clic sur P/R/A -> modifie le statut (état `att`) ; le statut excusé est écrasé s'il est modifié (il n'est pas re-sélectionnable). Interrupteur parents (défaut activé). « Enregistrer » -> toast `tSaved` puis `go('agenda')` après 900 ms.
États : pas d'état vide/chargement/erreur. Icônes : sparkles, send. Desktop : même colonne 720 px.

---

## 10. Écran `summary` (récapitulatif, prof)

**But** : clôture après la séance : stats, présence à vérifier, support, devoir, prochaine séance.

### Structure
1. Pastille verte avec `check` (animation scale) + « Séance terminée » + nom de séance.
2. 3 stats : durée, présents, messages.
3. Carte jaune « Présence à vérifier » (icône `clipboard-check`), texte, bouton « Vérifier » -> `attendance`.
4. « Support partagé » : ligne icône `file-text`, nom du fichier, « Envoyé au groupe ».
5. Champ « Devoir » (`textarea`, valeur préremplie).
6. Ligne prochaine séance (icône `calendar`).
7. Bouton « Envoyer le résumé et fermer » -> `agenda`.

### Textes
| Clé | FR | AR |
|---|---|---|
| sumT | Séance terminée | انتهت الحصّة |
| sumStats | 1 h 28 Durée ; 10/12 Présents ; 14 Messages | 1 h 28 المدّة ; 10/12 حاضرون ; 14 رسائل |
| sumAtt | Présence à vérifier | الحضور للتحقّق |
| sumAttP | Pré-remplie : 9 présents, 1 en retard, 2 absents. Un coup d’œil avant d’enregistrer. | معبّأ مسبقًا: 9 حاضرون، 1 متأخّر، 2 غائبان. نظرة سريعة قبل الحفظ. |
| checkAtt | Vérifier | تحقّق |
| sumShared | Support partagé | المحتوى المشارَك |
| sentToGroup | Envoyé au groupe | أُرسل إلى المجموعة |
| homework | Devoir | الواجب |
| homeworkV | Exercices 4 à 7 page 52, pour jeudi. | التمارين من 4 إلى 7 صفحة 52، ليوم الخميس. |
| nextSess | Prochaine séance : jeudi 9 octobre à 18:00 | الحصّة القادمة: الخميس 9 أكتوبر على 18:00 |
| sendClose | Envoyer le résumé et fermer | إرسال الملخّص والإغلاق |

Incohérences de données : « 10/12 Présents » (présents + retard) vs texte « 9 présents, 1 en retard, 2 absents » (l'écran présence compte 1 absent + 1 excusé) ; durée 1 h 28 contre créneau 18:00-19:30 (90 min).
Valeurs en dur (statistiques non calculées). Le champ devoir est modifiable mais non lié à un état. Icônes : check, clipboard-check, file-text, calendar. Desktop : colonne 560 px.

---

## 11. Écran `ended` (fin de séance, élève)

**But** : confirmation côté élève, accès aux ressources, devoir, prochaine séance.

### Structure
Icône `calendar-check` dans cercle vert 84 px (animation), `h1`, pastille « Présente · 1 h 28 » avec icône `check`, trois cartes (support avec icône `download` ; devoir en jaune avec `notebook-pen` ; prochaine séance avec `calendar` et icône `bell`), bouton « Retour à l’agenda » -> `agenda`.

### Textes
| Clé | FR | AR |
|---|---|---|
| endT | Séance terminée | انتهت الحصّة |
| youWere | Présente | حاضرة |
| fromProf | Partagé par M. Ben Ali | شاركه الأستاذ بن علي |
| supportName | Chap. 4 · Second degré.pdf | الفصل 4 · الدرجة الثانية.pdf |
| homework / homeworkV | Devoir / Exercices 4 à 7 page 52, pour jeudi. | الواجب / التمارين من 4 إلى 7 صفحة 52، ليوم الخميس. |
| nextSess | Prochaine séance : jeudi 9 octobre à 18:00 | الحصّة القادمة: الخميس 9 أكتوبر على 18:00 |
| backAgenda | Retour à l’agenda | العودة إلى الجدول |

Particularités : « Présente » est au féminin en dur (pas d'accord selon l'élève) ; durée « 1 h 28 » en dur ; les cartes support/rappel sont visuellement interactives (download, bell) mais **sans handler**. Pas de variante parent ni état « absent ». Icônes : calendar-check, check, file-text, download, notebook-pen, calendar, bell.

---

## 12. Calques et mécanismes transverses

- **Toast** (`flash(m)`) : pastille sombre avec coche verte, `role=status`, bas écran (96 px du bas), durée **2200 ms**, id incrémenté pour rejouer l'animation. Utilisé par : partage, main levée/baissée, admission, tout couper, planification, enregistrement de présence. (C'est ce que le prompt appelait « flash » : aucun écran quiz éclair.)
- **Chronomètres** : intervalle d'1 s sur `sec` (live) et `wait` (attente).
- **Accessibilité** : `aria-label` sur boutons icônes, `role=switch` + `aria-checked` sur les interrupteurs, `role=tablist`, `role=radiogroup`, `role=status`, `role=alertdialog`/`dialog`. Cibles tactiles 44 px minimum (48 à 68 px pour les CTA, 36 à 40 px pour quelques boutons secondaires). Les `aria-label` `prev`, `next`, `close`, `send` sont en anglais et non traduits.
- **RTL** : `dir` global ; sous-composants numériques (heures, compteurs, semaine) forcés `ltr` via `bdi`/`dir=ltr` ; curseurs d'interrupteur inversés via `flip`.

---

## A. Fonctionnalités présentes

| Fonctionnalité | Écrans / variantes |
|---|---|
| Agenda jour/semaine | agenda (mobile, 3 rôles), agendaDesk (prof desktop) |
| Planification de séance | plan (depuis agenda ou agendaDesk) |
| Récurrence hebdomadaire | plan (« Chaque semaine », hint jusqu'au 30 juin hors vacances) |
| Séance en ligne / présentiel | plan (choix), agenda parent (lieu Sfax avec `map-pin`) |
| Rappel / notification de séance | plan (interrupteur rappel 30 min avant et au début), notif (push + WhatsApp) |
| Notification parents des absents | attendance (interrupteur) |
| Salle d'attente | waiting (élève), lobby (compteur élèves en attente), live (panneau et feuille prof, admission), prejoin variante `early` |
| Vérifications préalables (micro, caméra, réseau) | lobby (prof), prejoin (élève, aperçu et niveau sonore) |
| Micro / caméra | prejoin, live (élève actif ; prof non câblé) |
| Mode économie de données | prejoin (interrupteur), live variante `weak` (bandeau, vidéos coupées, avatars gris, icône `wifi-low`) |
| Indicateur de qualité réseau | live (en-tête), lobby (Connexion) |
| Partage d'écran | live (prof : bouton + bandeau + « Arrêter » ; élève : vue du document + PiP) |
| Partage de support (PDF) | lobby (support à partager), live (document affiché), summary (« Envoyé au groupe »), ended (téléchargement) |
| Chat de séance | live (feuille ; badge « 3 » élève ; bouton prof), variante `chat` |
| Lever la main | live élève (bouton, toast, ✋ tuile), live prof (✋ dans liste, « Donner la parole ») |
| Réactions emoji | live élève (👍 👏 ❓ 🙌, cycle) |
| Liste des participants | live (panneau desktop prof, feuille mobile prof) |
| Couper tous les micros | live prof (feuille « Tout couper ») |
| Indicateur de parole | live (anneau vert + micro actif sur Aziz) |
| Terminer / quitter la séance | live (confirmation prof ; quitter élève direct) |
| Présence automatique et correction manuelle | attendance, summary (carte « Présence à vérifier »), ended (« Présente »), agenda parent (historique et mois) |
| Excuse d'absence côté parent | agenda parent (bouton « Prévenir d’une absence », non câblé), attendance (statut excusé) |
| Devoir | summary (saisie), ended (affichage) |
| Prochaine séance | summary, ended (avec cloche) |
| Vue enfant (primaire) | agenda `primaire`, prejoin (titre « Tu es prêt ? », bouton coloré) |
| Multi-enfants (parent) | agenda parent (onglets Yasmine / Adam) |
| Bilingue FR/AR + RTL | tous les écrans |
| Navigation latérale desktop | tous écrans sauf live (desktop) |
| Toast de confirmation | plan, live, attendance |

Absent de la maquette : quiz éclair, tableau blanc, enregistrement de la séance, sondages, salles de groupes, état vide/erreur/chargement, annulation ou modification d'une séance, vue mois de l'agenda, accès caméra refusé, audio seul (seul « économie de données » le remplace : vidéos des autres coupées, son et écran du prof conservés).

## B. Dépendances vers d'autres domaines

- **Groupes / classes** : groupe sélectionné à la planification (« Maths 9e · Groupe A »), pastille du groupe (« Ma »), couleur de matière, sidebar « Mes groupes ».
- **Utilisateurs et rôles** : prof, élève, parent (multi-enfants), enfant primaire ; salutations (Sami, Rania, Salma, Adam) ; nom du prof (M. Ben Ali, Mme Hela) ; initiales d'avatars.
- **Relations parent-enfant** : onglets enfants, notification des parents des absents, adresse envoyée aux parents, excuse d'absence signalée par le parent.
- **Notifications** : push à l'écran verrouillé (T-2 min), rappel 30 min avant et au début, notification parents ; canal **WhatsApp** (lien de séance) ; probable domaine « notification preferences ».
- **Supports de cours / bibliothèque de fichiers** : PDF « Chap. 4 · Second degré.pdf » (12 pages), partage en séance, envoi au groupe, téléchargement côté élève.
- **Devoirs** : champ « Devoir » (texte), affiché à l'élève ; lien probable vers un module devoirs/échéances (« pour jeudi »).
- **Présence / vie scolaire** : présence par séance, historique parent, ratio mensuel (8/9), excuses ; probable export vers le suivi pédagogique ou bulletin.
- **Calendrier scolaire** : vacances scolaires exclues de la récurrence, date de fin 30 juin, prochaine séance.
- **Visioconférence / temps réel (WebRTC)** : salle d'attente, flux audio/vidéo, partage d'écran, chat temps réel, réactions, mains levées, qualité réseau, lien de séance généré automatiquement (« Lien eLearn automatique »).
- **Géolocalisation / adresse** : séance en présentiel (adresse à Sfax).
- **Internationalisation** : FR et AR, direction RTL, polices, chiffres latins conservés.
- **Réseau / quotas de données** : économie de 4G (« environ 4 fois moins »).
- **Messagerie** : chat de séance, résumé envoyé (« Envoyer le résumé et fermer »), contact parent d'absence.

## C. Règles métier implicites

### Horaires et fenêtres
- Créneaux standard : 1 h 30 (18:00-19:30, 20:00-21:30 pour le prof), 1 h (élève 20:00-21:00, parent 15:00-16:00, 17:00-18:00). Durée par défaut du formulaire : 18:00 à 19:30.
- Jour affiché : mardi 7 octobre ; semaine du lundi 6 au dimanche 12 (la semaine de l'agenda desk dit « Semaine du 5 octobre » alors que les numéros commencent à 6 : incohérence). Semaine du lundi au dimanche en mobile, du lundi au samedi en desktop.
- Notification de début : 2 minutes avant (17:58 pour 18:00). Rappel configurable : 30 minutes avant et au début.
- Texte « Commence dans {m} min » prévu (démo 12 min) mais jamais affiché dans les données.
- Le CTA « Démarrer » / « Rejoindre » n'apparaît que pour la séance `live` ; les séances `later` n'ont pas de CTA (la fenêtre d'ouverture exacte n'est pas spécifiée : l'élève peut entrer en salle d'attente avant le démarrage, variante `early`).
- Récurrence hebdomadaire : même jour de la semaine (« tous les mardis »), jusqu'au 30 juin, hors vacances scolaires.
- Prochaine séance affichée : jeudi 9 octobre à 18:00 (récurrence bi-hebdomadaire de ce groupe).

### Salle d'attente et démarrage
- Salle d'attente activée par défaut ; les élèves en attente entrent **automatiquement** au démarrage par le prof (« startHint »). Pendant la séance, le prof peut aussi admettre individuellement (retardataires).
- Micro de l'élève **coupé à l'entrée** ; caméra coupée par défaut (prejoin) ; économie de données **activée par défaut**.
- Seul le prof termine la séance pour tous (confirmation obligatoire, tous déconnectés) ; l'élève quitte sans confirmation.
- Réseau faible : le système coupe automatiquement les vidéos et conserve audio et écran du prof (priorité au flux du prof).
- Seul le prof partage son écran (l'élève n'a pas le bouton) ; en mode partage la grille de tuiles se réduit (6 -> 4 mobile, 9 -> 5 desktop).
- Lever la main prévient le prof ; le prof peut « donner la parole » ; « Tout couper » met tous les micros élèves à off.

### Présence
- Présent si connecté **10 min ou plus** ; **en retard** après **18:10** (soit 10 min après l'heure de début) ; absent sinon (ou jamais connecté). Dans les données : connexion 18:14 -> retard ; connexions 17:57-18:03 -> présent.
- Pré-remplissage automatique, correction manuelle par le prof (P/R/A), validation explicite par « Enregistrer ».
- Statut « excusé » dérivé d'une absence signalée par le parent ; affiché comme Absent dans le sélecteur mais compté à part dans les compteurs.
- Les parents des absents (statut absent, hors excusés) sont notifiés si l'interrupteur est actif (défaut actif).
- Résumé parent : présence mensuelle en ratio (8/9) et segments par séance ; historique des 3 dernières séances.
- Après « Terminer » : possibilité de vérifier la présence « juste après » ; le résumé relance cette vérification avant l'envoi.

### Résumé et fin
- Le prof envoie le résumé à la clôture : support envoyé au groupe, devoir, prochaine séance, durée, présents, nombre de messages ; l'élève voit support téléchargeable, devoir, rappel de prochaine séance.
- Navigation après action : plan enregistré et présence enregistrée -> retour agenda après 900 ms ; toast 2,2 s.

### Incohérences notées dans la maquette (à clarifier avant implémentation)
- Résumé « 10/12 présents » et texte « 9 présents, 1 en retard, 2 absents » vs écran présence (9 présents, 1 retard, 1 absent, 1 excusé).
- « Aziz et 7 autres » (9 personnes) en prejoin vs 7 en salle d'attente (lobby) vs 11 participants (live/fin).
- Séance de l'élève : Physique 2e dans l'agenda élève, mais « Maths 9e · Groupe A » en prejoin, live, notif, ended (sessName fixe).
- Texte de préjoin et de fin : durée 1 h 28 pour un créneau de 1 h 30 (cohérent), mais le chronomètre démarre à 25:20.
- Heures du desktop (Physique Bac 15:00-16:30, 16:00-17:30) vs mobile (20:00-21:30).
- « Présente » (féminin fixe), `aria-label` anglais non traduits, « PDF · 12 pages » non traduit en AR.
- Plusieurs boutons sans handler : jour de la semaine, flèches prev/next, entrées de nav latérale, « Prévenir d’une absence », envoi chat, « Donner la parole », contrôles micro/caméra du prof, support et cloche de l'écran `ended`, boutons secondaires de la notification.
