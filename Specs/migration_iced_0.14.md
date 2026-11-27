# Migration de RustUI vers iced 0.14

État : **RustUI migré** sur la branche locale `iced-0.14` (accord d'Etienne du 2026-11-27). Les applications ne sont pas encore adaptées. Doc écrite le 2026-11-27 avant la migration, et tenue à jour pendant.

Cible : iced 0.14.0, avec iced_widget 0.14.2, iced_core / iced_graphics / iced_runtime 0.14.0, iced_winit 0.14.1, wgpu 27, cosmic-text 0.15. Il faut Rust 1.88 au moins ; la machine a rustc 1.92, et RustUI est déjà en édition 2024. Les signatures citées ici ont été lues dans les sources 0.14 téléchargées, pas seulement dans le changelog.

Lecteurs : Etienne, et les sessions des applications (Bool3D, Robot-Rust, ThermoSim, Simulateur électronique).

---

## 1. Ce qui change pour les applications

### 1.1 Règle de fond : une seule iced pour toutes

Une application et RustUI doivent compiler **la même iced**, sinon leurs `Element` sont incompatibles. Le jour où RustUI passe en 0.14, toute application qui met à jour sa révision de RustUI passe en 0.14 en même temps.

Comment chaque application tire RustUI aujourd'hui :

| Application | Dépendance RustUI | iced dans son Cargo.toml ? |
|---|---|---|
| Bool3D | git, rev `0241c98`, plus un `[patch]` local vers `../RustUI` | non |
| Robot-Rust (4 clients) | git `main`, sans rev (figée par le Cargo.lock) | `iced = "0.13"` dans `[workspace.dependencies]`, mais aucun client ne s'en sert |
| ThermoSim | git `main`, plus un `[patch]` local possible | **oui** : `iced = "0.13"`, pour son ancienne interface à `Message` |
| Simulateur électronique | git `main` | non |

Conséquence : si la migration arrive sur `main` et qu'elle est poussée, le prochain `cargo update` de Robot-Rust, de ThermoSim ou du Simulateur électronique les fait passer en 0.14 **sans prévenir**, et leur code peut casser (voir 1.3).

**Proposition :** faire la migration sur une branche `iced-0.14` de RustUI. Bool3D la suit par son `[patch]` local. `main` reste en 0.13 jusqu'à ce que les quatre applications soient prêtes, puis on fusionne.

### 1.2 Ce qui reste identique

Tout ce qui passe par les types de RustUI garde la même signature :

- Window, Screen, Panel, Splitter et les éléments (Text, Button, Input, CheckBox, Group) ;
- les menus (MenuBar, MenuIcon, ContextMenu, ImageMenu) et les effets (`open_file*`, `save_file`, `pick_folder`, `focus_input`…) ;
- view3d et view2d (API et événements), TextEditor (sauf le surligneur, voir 1.3), Chat ;
- `rust_ui::testing` / Harness.

Les gelés de la mémoire des consommateurs restent gelés. Aucun changement de signature RustUI n'est prévu par la migration elle-même.

L'aspect peut bouger un peu :

- la palette du thème est recalculée en Oklch dans iced 0.14 : les couleurs dérivées du thème (sélection, survol) changent légèrement ;
- la mise en page donne maintenant la priorité à `Shrink` sur `Fill` (#3045) : un élément `Shrink` dans une ligne à côté d'un `Fill` peut changer de largeur. Il faudra regarder les captures.

### 1.3 Ce que les applications devront modifier

Il s'agit uniquement de ce qu'elles utilisent d'iced, directement ou par les réexports `rust_ui::widget`, `rust_ui::keyboard`, etc. (inventaire en partie 2).

| Changement iced 0.14 | Qui est touché | Quoi faire |
|---|---|---|
| `canvas::Program::update(&self, state, event: &Event, bounds, cursor) -> Option<canvas::Action<M>>`, au lieu de `(event: Event) -> (event::Status, Option<M>)` | Robot-Rust ferme (`vue.rsc` ×3, `carte.rsc` ×1), Simulateur électronique (`VueCarte.rsc`) | Événement par référence ; renvoyer `Some(Action::publish(m).and_capture())`, ou `Action::capture()`, ou `None` |
| `canvas::Event` est maintenant `iced::Event` en entier (il gagne `Window`, `InputMethod`…) | les mêmes | Un `match` qui n'a pas de bras `_` doit en ajouter un |
| `canvas::Text` : `horizontal_alignment` / `vertical_alignment` deviennent `align_x` / `align_y`, et le champ `max_width` apparaît | Robot-Rust ferme (`vue.rsc`), Simulateur électronique (`VueCarte.rsc`) | Renommer, et garder `..Default::default()` |
| `progress_bar(..).height(h).width(w)` devient `.girth(h).length(w)` | Robot-Rust ferme (`arborescence.rsc`, `popups.rsc`), Bool3D (`panneaux.rsc`) | Renommer |
| `Space::with_width` / `with_height`, `horizontal_space()` disparaissent ; il reste `space().width(..)` | Bool3D (`panneaux.rsc`), Robot-Rust ferme (`zone.rsc`) | Remplacer |
| `container::Style` / `button::Style` gagnent le champ `snap: bool` | quiconque écrit le style sans `..Default::default()` ; ThermoSim l'utilise partout, Robot-Rust est à vérifier | Ajouter `..Default::default()` |
| Clavier : `KeyPressed` gagne `repeat` (bool), `KeyReleased` gagne `physical_key` | quiconque déstructure ces variantes sans `..` | Ajouter `..` |
| `text_input::Id` devient `widget::Id` ; `text_input::focus(id)` devient `widget::operation::focus(id)` | personne en direct (RustUI le cache derrière `Input::id` / `focus_input`) | — |
| `iced::application(title, update, view)` devient `application(boot, update, view)` ; `run_with_handle` devient `window::run` | ThermoSim seulement, si son ancienne interface lance encore iced elle-même (à vérifier ; sinon RustUI s'en charge) | — |
| Abonnements clavier unifiés : `keyboard::on_key_press` est retiré, il reste `keyboard::listen()` | RustUI seulement (`Window.rsc`) | — |
| Surligneur `advanced::text::highlighter::Highlighter` : trait inchangé entre 0.13 et 0.14 (vérifié par diff) | Bool3D (`Coloration.rsc`) | rien, sauf l'adaptation au type `Font` de cosmic-text 0.15 si elle se voit |
| ThermoSim : ancienne interface à `Message`, `iced = "0.13"` déclaré à part | ThermoSim | Passer sa ligne à `iced = "0.14"` le même jour, et adapter ses 4 fichiers `ui/` + `app/mod.rs` (styles, `Task`) |
| Tailles : `Pixels` et `Length` ne se font plus depuis `u16`, mais depuis `u32` ou `f32` (un littéral entier passe toujours) | quiconque passe une **variable** `u16` à un widget iced (`.size(n)`, `.spacing(n)`, `.width(n)`) | `u32::from(n)` ou `f32::from(n)`. Les méthodes RustUI qui prennent des `u16` (`Input::size`, `set_padding`…) restent en `u16` |
| `checkbox(label, coché)` devient `checkbox(coché).label(label)` | quiconque fait une case iced brute | Remplacer |
| `Space::new(w, h)` devient `Space::new().width(w).height(h)` | idem que `Space::with_width` | Remplacer |
| `horizontal_rule(h)` devient `rule::horizontal(h)` | quiconque l'utilise en direct | Remplacer |
| `rust_ui::testing::layout_of` et `capture_png` prennent `&mut Element` (la mise en page d'un widget est `&mut self` en 0.14) | aucune application ne les appelle aujourd'hui (`Harness` ne change pas) | `&mut vue` |
| Moteur logiciel (tiny-skia : tests `rust_ui::testing`, machine sans GPU) : iced_tiny_skia 0.14.1 panique au second dessin d'une image qu'il n'a pas pu lire | les boutons à image de RustUI sont protégés (fichier absent : place vide) ; une `image` iced brute dans `add_widget` ne l'est pas | Ne pas passer de chemin d'image inexistant à un widget iced brut |

Pour **Bool3D** concrètement : `progress_bar` et `Space` dans `panneaux.rsc`, et rien d'autre de connu à ce jour. Les `pick_list`, `mouse::Button`, `keyboard::Key` / `Named` / `Modifiers` et `Color` / `Font` / `Padding` qu'il utilise gardent leur forme. La liste sera complétée à la compilation de Bool3D sur la branche.

---

## 2. Inventaire : ce que les applications utilisent d'iced aujourd'hui

Inventaire en lecture seule du 2026-11-27, hors `target/` et `backup/`.

**En direct (`iced::` dans le code) :** seul ThermoSim, dans 7 fichiers (`app/mod.rs`, `ui/about.rs`, `ui/material_popup.rs`, `ui/side_panel.rs`…). Il utilise Element, Task, Subscription, Alignment, Length, Color, Border, `container::Style`, `keyboard::Key`, `mouse::Button` et `time`. Bool3D, Robot-Rust et le Simulateur électronique n'écrivent jamais `iced::`.

**Par les réexports de RustUI** (`pub use iced::{widget, keyboard, mouse, …}` dans `lib.rs`) :

| Famille | Bool3D | Robot-Rust | Simulateur élec. |
|---|---|---|---|
| Valeurs (`Color`, `Point`, `Size`, `Rectangle`, `Vector`, `Padding`, `Length`, `Font`, `Border`, `Alignment`, `Pixels`) | oui | oui | oui |
| Clavier (`Key`, `Named`, `Modifiers`, `keyboard::Event`) | oui (raccourcis, Entrée, Tab, flèches) | 1 usage | `ModifiersChanged` |
| Souris (`mouse::Button`, `Cursor`) | `Button::Left` / `Right` | canvas | canvas |
| Widgets iced bruts passés à `Panel::add_widget` | `pick_list` (×11), `progress_bar`, `container`, `Space` | `pick_list`, `progress_bar`, `scrollable`, `button`, `image`, `column`, `row`, `stack`, `text_input` | `text_editor` |
| `canvas::Program` à travers `Panel::add_canvas` / `add_widget` | — | 6 programmes (ferme, reglage) | 1 (`VueCarte`) |
| `widget::image::Handle` | — | 18 usages | — |
| `Task` / `window` (passerelle legacy) | — | ferme : `window::resize_events` + `Task::none` | — |
| Surligneur (`advanced::text::highlighter`) | `Coloration.rsc` | — | — |

**Fuites d'iced dans l'API de RustUI elle-même**, c'est-à-dire là où une signature RustUI expose un type iced :

- `Panel::add_widget(element: impl Into<Element<'a, E>>, …)` : la porte ouverte à tout widget iced ;
- `Panel::add_canvas(program: impl canvas::Program<E>, …)` ;
- `Window::legacy*` (passerelle, Task, Subscription) ;
- les événements view3d / view2d qui portent `keyboard::Key`, `Modifiers` et `mouse::Button` ;
- `TextEditor<Highlighter>`, dont le paramètre est le trait iced ;
- les types valeur partout (`Color`, `Size`, `Point`…).

---

## 3. Façade : déconnecter les applications d'iced ?

### 3.1 Ce qui est déjà acquis

Au niveau de **Cargo**, c'est presque fait : Bool3D, les 4 clients de Robot-Rust et le Simulateur électronique ne déclarent plus iced, et prennent les options d'iced par les features de RustUI (`canvas`, `image`, `tokio`, `wgpu`). Il reste ThermoSim, à cause de son ancienne interface, et la ligne morte de `[workspace.dependencies]` de Robot-Rust.

Au niveau du **code**, en revanche, les applications dépendent d'iced par les réexports : ce sont des types iced sous un autre chemin. Une évolution d'iced les atteint quand même (voir le tableau 1.3).

### 3.2 Proposition, en trois niveaux

**Niveau 1, à faire avec la migration (coût faible, environ 1 jour).** Il fermerait tout ce que la migration 0.14 casse chez Bool3D, et une bonne part chez Robot-Rust.

- `Panel::add_choice(options, selected, on_select)` : liste déroulante, au lieu d'un `pick_list` brut. Elle couvre les 11 de Bool3D et les 4 de Robot-Rust.
- `Panel::add_progress(fraction)` avec `.height(px)` : au lieu de `progress_bar`, dont la signature change justement en 0.14.
- `Panel::add_space(w, h)` : au lieu de `Space`.
- `rust_ui::ImageHandle`, une enveloppe RustUI (`from_path`, `from_bytes`, `from_rgba`), et `Panel::add_image(handle)` pour l'afficher. Elle couvre les 18 usages de Robot-Rust.
- `rust_ui::MouseButton` (Left, Right, Middle, Other) dans les événements view3d / view2d, à la place de `mouse::Button`. Le type est petit et stable.

Ce sont des ajouts compatibles : `add_widget` reste. Chaque application migre à son rythme.

**Niveau 2, plus tard et à décider (coût moyen, environ 3 à 5 jours, plus le temps des applications).**

- Un trait de dessin RustUI qui remplace `canvas::Program` dans `add_canvas` (« dessine ceci, voici l'événement souris ») ; ou bien orienter les programmes canvas vers `view2d`, qui existe déjà et ne montre pas iced. C'est la plus grosse fuite restante : 7 programmes, chez Robot-Rust et le Simulateur électronique. `canvas::Program` a justement changé de forme en 0.14.
- Un trait `rust_ui::Highlight` simplifié (une ligne de texte vers des plages colorées) pour TextEditor, au lieu du trait iced. Une seule application est concernée.
- Les types clavier de RustUI : `Modifiers` est facile à envelopper. En revanche, une copie de `Key` / `Named` (environ 300 variantes) coûterait beaucoup pour peu de gain, car ces types n'ont pas bougé entre 0.13 et 0.14. Je propose de garder le réexport et de pousser les raccourcis par chaînes (`add_shortcut("Ctrl+F", …)`, qui existe déjà).

**Ce qui ne peut pas être couvert (ou ne vaut pas la peine) :**

- `add_widget` : par nature, c'est la sortie de secours pour un widget iced quelconque. Il reste, documenté « non isolé d'iced » ;
- `Window::legacy*` (passerelle Task / Subscription de ThermoSim et de la ferme) : elle disparaîtra quand ces applications n'en auront plus besoin. Pour la ferme, l'usage est `resize_events`, que `Window::on_resize` remplace déjà ;
- les types valeur (`Color`, `Point`, `Size`, `Rectangle`, `Vector`, `Length`, `Padding`, `Font`, `Border`) : ils sont stables depuis plusieurs versions d'iced. Les envelopper imposerait des conversions partout, dans RustUI comme dans les applications, pour un gain quasi nul. Je propose de garder les réexports et de les déclarer « surface stable ».

### 3.3 Recommandation

Faire le **niveau 1 avec la migration** : il absorbe les changements 0.14 qui touchent Bool3D (`progress_bar`, `Space`) avant même qu'ils le touchent. Décider du **niveau 2** après, application par application. Ne pas viser une isolation totale : le coût dépasserait le bénéfice tant qu'iced reste le seul moteur.

---

## 4. La migration dans RustUI (plan)

Volume touché dans RustUI :

- 14 widgets maison : text_editor, Mesure, Pisteur, Poignees, les 6 calques de Viewport, Deroulant, Icone, layer, et l'overlay PanneauDeroulant ;
- 8 `on_event` ;
- 5 `canvas::Program` : Curve, Canvas2d, Engrenage, Marque, et `add_canvas` ;
- 1 `shader::Program` / `Primitive` (Viewport) ;
- l'éditeur, qui utilise les internes d'iced_core / iced_graphics (`text_editor.rsc`, plus `testing/capture.rsc` et `view3d/Image.rsc` pour le texte hors fenêtre) ;
- view3d : environ 9 500 lignes wgpu, dont 24 `entry_point:` et 15 `Maintain`.

Ordre prévu, chaque étape compilée et testée :

1. Cargo : iced / iced_core / iced_graphics / iced_tiny_skia 0.14. Les crates de view3d s'alignent sur ce qu'iced_wgpu 0.14 compile déjà (glam, bytemuck), pour ne rien compiler de plus. Puis rfd, png et pollster à vérifier.
2. Widgets : `on_event` devient `update(&Event)` (`&mut self`, `shell.capture_event()` et `request_redraw`), retrait d'`Overlay::is_over`, `Layout::children`.
3. Clavier : `keyboard::listen()` au lieu d'`on_key_press`, et `Msg::Key` filtré sur `KeyPressed`.
4. Canvas : les 5 programmes internes passent à la nouvelle forme d'`update`.
5. Éditeur : cosmic-text 0.15 et les internes d'iced_graphics 0.14 (c'est le point risqué n°2). Il faut garder le défilement horizontal, la barre verticale, la ligne arrêtée, les numéros de ligne et la sélection sans le focus.
6. view3d / wgpu 27 :
   - `entry_point: Some(..)`, plus `compilation_options` et `cache` ;
   - `Maintain` devient `PollType` ;
   - copies de textures renommées ;
   - `request_adapter` renvoie un `Result` ;
   - trait `shader::Pipeline` (#2876).
7. **Rendu réactif (point risqué n°1).** iced 0.14 ne redessine plus de lui-même : l'accumulation du path tracing, le débruiteur, les préchargements (`preparations`), les animations et le lecteur de Bool3D doivent demander chaque image par `shell.request_redraw()`. Le compositor est aussi créé paresseusement : le rendu hors fenêtre (`render`, `render_with_samples`, `render_sheet`) a son propre device, à vérifier quand même.
8. Styles : nouveaux champs (`snap`, fond de scrollable, ombre des menus), et palette à revérifier sur les captures.
9. `PowerPreference::HighPerformance` par défaut dans iced 0.14 : c'est sans effet sur la RTX 5090, à noter pour les portables.

Ce qui n'est **pas** dans cette migration : le path tracing sur les cœurs RT (`EXPERIMENTAL_RAY_QUERY`, BLAS / TLAS). Il est rendu possible par wgpu 27 et fera une étape à part.

## 5. Accords nécessaires

- **Etienne, directement** : changer la version d'iced change toutes les dépendances de RustUI (wgpu 27, cosmic-text 0.15, cryoglyph…), et la règle de RustUI est qu'aucune dépendance ne change sans son accord direct. La demande m'est arrivée par Bool3D ; il faut sa confirmation à lui avant de toucher Cargo.toml.
- Sessions Robot-Rust, ThermoSim, Simulateur électronique : les prévenir avant toute fusion sur `main`.
- Pas de push sans accord d'Etienne.

## 6. Ce qui a été fait dans RustUI (branche `iced-0.14`)

- Cargo : iced, iced_core, iced_graphics, iced_tiny_skia en 0.14. Aucune autre dépendance ajoutée : wgpu vient de `iced::wgpu` (réexport d'iced 0.14), glam et bytemuck restent en 0.25 / 1, comme dans iced_wgpu 0.14.
- Widgets : `update(&Event)`, `layout` et `operate` en `&mut self`, `overlay` avec le viewport. Les programmes canvas et shader internes gardent leur logique : une méthode `reagir` dans la forme 0.13, traduite par `widgets::canvas_action`.
- view3d :
  - `shader::Pipeline` (le `Gpu` est créé par iced au premier dessin) ;
  - wgpu 27 : `entry_point: Some`, `compilation_options`, `cache`, `depth_slice`, `PollType`, `TexelCopy*`, `request_adapter` en `Result` ;
  - le pipeline devant être `Sync`, la réception des travaux de fond passe sous `Mutex`.
- Le programme shader de view3d ne peut publier qu'un message par événement en 0.14. Deux sorties d'un même geste (caméra et `CameraChanged`, `Hovered` et `Pointer`) passent ensemble (`Sortie::Plusieurs`, interne) et arrivent à l'application dans le même ordre qu'avant.
- **Rendu réactif :** iced 0.14 ne redessine que sur demande. La vue 3D redemande une image quand sa scène change (pièces, versions, préchargements, style), puis tant que des préparations sont en cours ou que le path tracing accumule. Sans cela, des pièces ajoutées ne s'affichaient qu'au premier mouvement de souris. Test `rendu_progressif_et_compteur` étendu.
- Clavier : `keyboard::listen()` filtré sur `KeyPressed`, qui ne reçoit, comme `on_key_press` en 0.13, que les touches qu'aucun widget n'a prises.
- Éditeur : API d'éditeur 0.14 (`selection()` pour le dessin, `copy()` pour le texte, `cursor()` pour la position), cosmic-text 0.15 ; l'API `Content` de RustUI ne change pas.
- Vérifié :
  - 116 tests de la bibliothèque (toutes options), 8 tests GPU (`--ignored`), 25 et 35 tests sans options et avec `testing` ;
  - clippy : les 3 avertissements habituels ;
  - l'exemple `vue3d` ouvert dans une vraie fenêtre : les pièces s'affichent sans geste.

## 7. PathTracing RT (cœurs RT), après la migration

Demandé par Etienne le 2026-11-27 (option A).

- `RenderStyle::RayTracedRt`, « PathTracing RT », ajouté à `RenderStyle::ALL`. `RayTraced` s'appelle maintenant « PathTracing shader ». `RenderStyle::label()` donne le nom de l'icône.
- **Même image :** même shader (`rendu.wgsl`), dont seule la fonction `lancer` est remplacée par un `rayQuery` (`rendu_rt.wgsl`), avec les mêmes matières, les mêmes tirages, le même débruiteur et le même affichage. Les deux images sont identiques au pixel près (test `pathtracing_rt_comme_le_shader`, avec coupe, verre et miroir).
- **Pourquoi un device à part :** iced 0.14 crée le device de la fenêtre sans aucune feature, et rien ne permet de le changer. Le ray query de wgpu 27 (`EXPERIMENTAL_RAY_QUERY`, `unsafe ExperimentalFeatures::enabled()`, Vulkan seulement) doit être demandé à la création du device. `PontRt` ouvre donc un device Vulkan à lui, un seul pour tout le programme, et y fait tourner le `Traceur` en mode RT :
  - un BLAS par maillage, construit par la carte, sans arbre sur le CPU ;
  - un TLAS des instances, refait à chaque changement ;
  - l'image débruitée et affichée y est relue, puis recopiée dans une texture du device de la fenêtre, seulement quand elle a changé ;
  - une passe pose ensuite cette texture à la place de la vue.
- **Repli :** sans ray query sur la machine (`View3d::rt_cores_available()`), `RayTracedRt` se rabat sur `RayTraced`, sans plantage. Les applications n'ont rien à régler : ni `WGPU_BACKEND`, ni option.
- **Indicateur :** en bas à droite, `RT · 37 / 64 · 152,0 éch./s` pendant l'accumulation, puis `RT · 64 / 64 · 0,42 s` une fois fini. `View3d::raytrace_stats()` rend un `RaytraceStats` (samples, target, elapsed, samples_per_second, finished, rt_cores).
- **Banc :** `comparer_shader_et_coeurs_rt` (ignoré), en 1280 × 720, `--release`, sur RTX 5090. Le temps par échantillon et par pixel est le plus court de 3 rendus.

| Scène | Préparation shader / RT | Par échantillon shader / RT | Rapport |
|---|---|---|---|
| 1 sphère, 250 000 triangles | 0,5–0,7 s / 0,13 s | 4,6–4,8 ms / 0,25–0,31 ms | ≈ 15–19× |
| 8 sphères (2 M de triangles), verre, miroir, coupe | 1,7–1,8 s / 0,8 s | 12,5–12,8 ms / 0,48–0,60 ms | ≈ 21–26× |

- **À l'écran :** la recopie entre les deux devices coûte un peu à chaque image. Sur une petite scène, comme les deux cubes de l'exemple, le shader reste plus rapide ; c'est sur une scène lourde que les cœurs RT gagnent. L'exemple `vue3d` démarre dans un style avec `VUE3D_STYLE=rt` ou `shader`.

## Journal

- 2026-11-27 : doc écrite, inventaire fait, sources iced 0.14 lues. Aucun code modifié.
- 2026-11-27 : accord d'Etienne pour la migration. RustUI migré sur la branche `iced-0.14` (commits locaux). Les applications restent à adapter : Bool3D d'abord, par son `[patch]` local.
- 2026-11-27 : PathTracing RT (option A d'Etienne) : voir partie 7.
