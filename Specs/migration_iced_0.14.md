# Migration de RustUI vers iced 0.14

État : **étude, aucun code modifié**. Doc écrite le 2026-11-27 avant la migration, et tenue à jour pendant.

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

## Journal

- 2026-11-27 : doc écrite, inventaire fait, sources iced 0.14 lues. Aucun code modifié.
