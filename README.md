# rust_ui

Les widgets [iced](https://iced.rs) partagés, et une façon de décrire une
application par écrans, entre **Robot-Rust** (chaîne d'annotation d'un robot
désherbeur), **ThermoSim** (simulateur thermique de bâtiments) et le
**Simulateur électronique**. Des applications sans aucun rapport, la même
fenêtre.

```toml
rust_ui = { git = "https://github.com/webshaker/RustUI" }
```

**RustUI est écrit en [Crust](https://github.com/webshaker/crust)** (fichiers `.rsc`, Rust avec des classes).
Pour l'utiliser, rien à installer : cargo récupère `crust-build` tout seul. Pour modifier
ses sources, installer `cargo-crust`, `crust-lsp` et l'extension VS Code Crust (voir le
README de Crust).

## Deux façons de s'en servir

1. **Les widgets seuls** (ci-dessous) : l'application garde sa boucle iced, son
   `Message`, son `update` et sa `view`, et y place les widgets de RustUI.
2. **L'application décrite par écrans** (`Window`) : RustUI possède la boucle.
   L'application n'a ni `Message` ni `update` ni dépendance à iced : des
   données (un `Document`), des fonctions qui remplissent les panneaux, et des
   actions `|doc| ...` qui modifient les données. C'est ce que fait le
   Simulateur électronique.

### L'application décrite par écrans

```rust
use rust_ui::{Direction, MenuBar, Panel, Window};

fn main() -> rust_ui::AppResult {
    let mut w = Window::new("Mon application", 1200.0, 700.0);
    let home = w.add_screen("home");               // un écran, par son nom
    home.add_menu(menus);
    home.add_toolbar(outils);
    home.add_statusbar(etat);
    let split = home.add_splitter(Direction::Horizontal, [1, 2, 1]);
    split.add_panel(gauche);                       // une fonction par panneau
    split.add_panel(centre);
    split.add_panel(droite);
    w.add_shortcut("Ctrl+Z", Document::annuler);   // touche → méthode
    home.add_shortcut("Delete", Document::supprimer); // valable sur cet écran
    w.show("home");
    w.run(Document::default())
}

/// Reçoit l'écran affiché, le panneau, les données.
fn gauche(_ecran: &str, p: &mut Panel<Document>, doc: &Document) {
    p.set_width(270.0);                            // sinon : sa part du découpage
    p.add_section("Sélection");
    p.add_line("Valeur", doc.valeur.to_string()).color(rust_ui::ORANGE);
    p.add_row(|r| {
        r.add_button("Pause   (F8)", Document::pause).small();
        r.add_text("EN PAUSE").color(rust_ui::ORANGE);
    });
    p.add_button("Supprimer", Document::supprimer).secondary().enabled(doc.selection.is_some());
}
```

Chaque `add_*` rend l'élément, qui se règle en chaîne (`.color()`,
`.size()`, `.mono()`, `.small()`, `.selected()`...). Un texte : `.single_line()` le garde sur une ligne, rogné ; `.truncate()` aussi, coupé à la place qui reste et fini par « … », le texte complet en bulle au survol quand il est coupé (barre d'état).

| | |
|---|---|
| `Window` | `add_screen`, `show`, `set_icon` (RGBA), `set_icon_file` (option `image`), `screen_from` (l'écran affiché suit les données), `title_from`, `add_shortcut`, `add_modal`, `add_context_menu` (clic droit : ouvert à la souris tant qu'une condition est vraie ; `ContextMenu` : `item`, `checked`, `separator`, `disabled`, `.icon(chemin)` (option `image`) ; `on_close` au clic dehors ou Escape), `add_timer` (option `tokio`), `around_actions` (toute action passe par là : historique d'annulation, recalculs), `on_close`, `on_resize` (taille de la fenêtre en pixels logiques, au premier affichage puis à chaque changement), `run` |
| `Screen` | `add_menu` (`MenuBar` : `menu` puis `item`, `item_if`, `separator` (trait fin, inerte ; aussi dans un sous-menu et `MenuItem::separator()`), `submenu` (flèche à droite)…, `.icon(chemin)` (option `image`) : une image de 16 px devant la dernière entrée ajoutée, dans un sous-menu `s.item(…); s.icon(…);`, sur `MenuItem` aussi ; `button(icône, enabled, action)` avec `MenuIcon::Stop`, `Play`, `Pause`, `Record` (disque rouge, rouge vif quand `.active(true)`) : un bouton-icône après le dernier menu, de la hauteur des titres, grisé si `enabled` est faux, `.active(bool)` le surligne, `.tooltip(texte)`), `add_toolbar`, `add_statusbar`, `add_panel`, `add_splitter`, `add_shortcut` |
| `Splitter` | `add_panel`, `add_splitter` ; les bordures se tirent à la souris (seules les deux voisines changent) — `weights`, `set_weights`, `on_resize` (noter les parts au lâcher, pour les retrouver au lancement suivant) |
| `Panel` : textes | `add_text`, `add_title`, `add_section`, `add_note`, `add_line` (libellé / valeur) |
| `Panel` : commandes | `add_button` (`.primary()`, `.secondary()`, `.small()`, `.accent(c)`, `.tab()`, `.flat()`, `.link()`, `.swatch(c)`, `.tooltip(t)`), `add_image_button` (option `image` ; `.enabled(false)` : image à 35 %, sans fond au survol), `add_image_menu(icône, colonnes, \|m\| { m.section(titre); m.entry(icône, libellé, action); })` (bouton à image qui déroule sous lui une grille d'entrées icône + libellé ; `section` met un titre sur toute la largeur, les entrées suivantes repartent à une nouvelle ligne, un trait fin sépare deux sections ; une entrée lance son action et ferme, un clic dehors ou Escape ferme ; garde `.size(n)` et `.tooltip(t)` ; option `image`), `add_screen_button`, `add_input` (`.width(px)`, `.size(n)`, `.on_submit(action)` : Entrée, `.id(nom)` : pour `focus_input`, `.enabled(false)` : grisé, sans saisie), `add_checkbox`, `add_switch(gauche, droite, à_droite, \|d, à_droite\| ..)` (interrupteur entre deux choix, un texte de chaque côté : cliquer un texte le choisit, cliquer la pilule bascule ; un texte vide n'est pas affiché et en fait un marche/arrêt ; `.size(n)`, `.tooltip(t)`, `.enabled(false)`), `add_slider` |
| `Panel` : groupes | `add_row`, `add_column`, `add_scroll` (`.from_bottom()` pour un journal), `add_tabs(TabsPosition::Bottom, &["Arbre", "Simulation"], actif, |d, k| d.onglet = k, |p, k| ...)` (onglets : barre en haut ou en bas, comme les intercalaires d'un classeur : le contenu sur une feuille encadrée, l'onglet actif (lu dans les données) de sa couleur et raccordé sans trait, les autres plus sombres et derrière, chacun de la largeur de son titre, alignés à gauche ; le contenu de l'onglet actif seul est construit, dans toute la hauteur restante, un `add_scroll` y défile ; un clic sur un autre onglet appelle l'action ; `.enabled(k, false)` grise l'onglet `k`), `add_separator`, `add_space`, `add_gap`, `add_swatch` |
| `Panel` : widgets | `add_grid(&colonnes, |d, clic: GridClick<Cle>| ..., |g| { g.row(|r| { r.key(cle).style(RowStyle::Total); r.text(..).span(3); r.text(..).span_rest(); }); g.select(cle); g.plain_rows(); })` (grille façon tableur : une seule sorte de ligne, style `Normal` / `Title` / `Total`, `background`, `bold`, `color`, cellules fusionnées ; chaque ligne porte une clé de l'application ; un seul évènement `GridClick { key, column, button, double, modifiers }` ; style par ligne et par cellule, la cellule l'emportant : `color`, `background`, `bold`, `italic`, `underline`, `strikethrough`, `size`, `regular()` ; en-tête fixe, défilement vertical et de côté, `Grid::min_width` / `min_panel_width` ; un titre sur plusieurs colonnes : `TableColumn::title_span(n)`, aligné à part par `title_left` / `title_center` / `title_right`), `add_tree`, `add_check_tree` (cases à cocher, `Node::checked` / `Node::check`, état `Check::Mixed` ; propagation aux enfants au choix ; quand la ligne `Node::selected` change, la zone qui défile autour de l'arbre l'amène au milieu si elle est cachée, une fois, après la mise en page), `add_check_tree_shared(&Arc<Vec<Node<K>>>, ...)` (le même sur un arbre partagé que l’application garde d’une image à l’autre : rien n’est recopié, seules les lignes ouvertes sont construites), `add_canvas` (option `canvas`), `add_curve`, `add_widget` (tout widget qui produit ses propres événements ; `rust_ui::disabled(élément)` le grise et le rend inerte, pour un `pick_list` par exemple : l'éditeur de code `editor::TextEditor`, dont `.on_right_click(\|\| msg)` : le curseur va sous la souris, sauf dans la sélection, puis le message, pour un menu contextuel ; `.stopped_lines([l1, l2])` (ou `.stopped_line(Some(l))`) surligne des lignes arrêtées, bande jaune foncé et numéro jaune ; `Content::reveal_line(l)` fait défiler jusqu’à une ligne cachée, au milieu, sans toucher au curseur ni à la sélection...) |
| `Panel` : réglages | `set_width`, `set_height` (taille fixe : la place ne se tire pas), `set_min_size` (minimum quand on tire une bordure, 40 px par défaut), `hide`, `set_scroll`, `set_padding`, `set_spacing`, `set_background`, `set_centered`, `on_resize` (taille réelle du panneau après la mise en page, au premier affichage puis à chaque changement : pour régler les parts d'un `Splitter` selon la place) |
| effets d'une action | `open_file`, `open_file_in` (dans un dossier donné), `open_file_with_choice` (avec une liste de choix dans la fenêtre, et le rang choisi), `save_file`, `pick_folder`, `copy_to_clipboard`, `focus_input(nom)` (le focus au champ `.id(nom)`, curseur à la fin), `show_screen`, `quit` |
| pilotage par l'application | `Window::add_automation(\|d\| d.demande.take(), \|d, r\| d.reponse = Some(r))` : après chaque mise à jour, `UiRequest::Describe` rend l'arbre de ce qui est affiché (`UiNode` : fenêtre, barre de menus et entrées, écran, barre d'outils, panneaux, barre d'état, modales ouvertes la plus haute d'abord ; textes, lignes, boutons, champs, cases, interrupteurs, onglets, vues, widgets ; `enabled`, `selected`, `primary`, `tooltip`, `covered` sous une modale ; `to_text()`, `find`, `get(id)`, `buttons_named(libellé)`) ; `UiRequest::Act { id, action }` clique, coche (ou choisit la droite d'un interrupteur) ou saisit (`UiAction::Click`, `Check`, `SetText`) comme l'utilisateur, par `around_actions` ; réponse `Done`, `Disabled`, `Covered`, `NotFound` ou `WrongAction` ; chaque élément a son rectangle à l'écran (`rect`, en pixels de la fenêtre, à la dernière image, défilement compris ; `UiNode::at(x, y)` : l'élément sous un point) ; `UiRequest::Click { x, y, button, double, modifiers }` joue un clic à l'image suivante par le chemin de la vraie souris (survol, appui, relâché), donc dans n'importe quel widget, et `UiReply::Clicked(élément sous le point)` |
| tests (option `testing`) | `testing::Harness` : la fenêtre sans l'ouvrir — `press("Ctrl+Z")`, `data()`, `layout(w, h)`, `capture(w, h, png)` |
| vue 3D (option `view3d`) | `Panel::add_view3d(&doc.vue, \|d\| &mut d.vue, \|d, ev\| …)` ; `view3d::View3d` (dans le document) : `add_mesh`, `update_mesh`, `update_mesh_colors`, `set_instance` (`Solid`, `Ghost`, `Wire`, `Hidden`, arêtes, surbrillance ; `in_grid: false` : le maillage n'agrandit pas la grille, pour une vignette posée devant la caméra, toujours compté pour le cadrage et la profondeur), `set_tag`, `set_preload` (une pièce cachée préparée d’avance, en tâche de fond après les visibles : la montrer ne la fait pas manquer une image), `set_section` (coupes en aplat ; `set_section_visible(Some(couleur))` dessine le plan, limité à la boîte des maillages coupés, translucide et cerné), `set_axes_style` (`Gizmo`, ou `SketchUp` : droites infinies, noms X, Y, Z en texte droit au bord de la vue — `set_axis_labels`), outils de l'application en navigation SketchUp : `Drag` (glisser à gauche, avec le rayon), `Pointer` (`set_pointer_events`), `Key` et `ModifiersChanged` (`set_key_events`, `set_nav_keys`), `Wheel` (Ctrl + molette, `set_wheel_events` ; Maj + molette, `set_shift_wheel_events` ; Alt + molette, `set_alt_wheel_events`), `set_markers` (poignées de taille fixe, désignées en premier), `set_overlay_lines` (traits par-dessus : `Solid`, `Dashed`, `HiddenDashed` pointillés là où ils sont cachés, `Visible` rien là où ils sont cachés ; `width` en pixels, constante à tout zoom), `set_overlay_labels` (étiquettes de texte ancrées en 3D, `OverlayLabel { position, text, color, background, size_px }` : centrées sur la projection de la position, devant tout, taille fixe en pixels, fond arrondi optionnel, cachées derrière la caméra ; dans tous les styles, dans `render` et dans chaque case de `render_sheet`, comme les traits par-dessus), `set_cursor`, `set_background` / `set_background_preset` (`BackgroundPreset` : noir, anthracite, gris, gris clair, blanc, bleu nuit ; grille et noms des axes lisibles sur chacun), `set_background_picker` (icône du coin haut droit, `BackgroundChanged`), `set_render_style` (`RenderStyle::Shaded` « Lissée » ; `Shadowed` « Ombrée » : ombres portées en temps réel, même soleil que `RayTraced`, sur le sol à z = 0 selon `set_ground_shadows` ; `Sketch` « Croquis » : croquis au crayon sur papier, contours tremblés, hachures par paliers, lavis `set_sketch_wash`, fantômes en croquis atténués par leur opacité ; `RayTraced` « PathTracing » : lancer de rayons progressif sur la carte graphique, la scène parcourue par le shader ; `RayTracedRt` « PathTracing » aussi : la même image, la scène parcourue par les cœurs RT (ray query de wgpu, expérimental, Vulkan, sur un device à part ; sans ray query sur la machine, `RayTraced` ; `View3d::rt_cores_available`) ; `RenderStyle::label` (le nom de l'icône) ; `RenderStyle::offerts()` (les styles de la liste de l'icône : un seul path tracing, `RayTracedRt` avec les cœurs RT, sinon `RayTraced` ; `set_render_style` accepte les deux) ; `raytrace_stats` (échantillons faits et visés, temps, échantillons par seconde, cœurs RT ; affichés en bas à droite) ; ombres douces, sol qui reçoit les ombres `set_ground_shadows`, à la hauteur `set_ground_height` (z = 0 par défaut ; le bas de la scène pour qu’une pièce centrée sur l’origine s’y pose entière, en Ombrée comme en PathTracing), son opacité `set_ground_opacity(a)` (0 à 1, 1 par défaut : un fondu ; la grille s'efface avec lui ; 0 : comme sans sol ; en PathTracing, mélange en lumière linéaire), matière par pièce `set_instance_material(id, Material { roughness, specular, metallic, transmission, ior, tint })` (`metallic` 1 : métal, reflet de la couleur de la pièce ; rugosité sous 0,1 : miroir, reflets nets de miroir en miroir ; en Lissée et Ombrée, reflet d’un ciel en dégradé ; `transmission` 1 : verre, réfracté selon `ior` (1,5), teinté par sa couleur, ombre claire ; en Lissée et Ombrée, un fantôme léger ; `tint` 0 : la lumière transmise garde sa couleur, et avec `ior` 1 un simple voile, pour voir à travers un capot), `set_raytrace_samples`, `set_raytrace_seed(n)` (la graine du bruit, 0 par défaut : en changer à chaque image d'une vidéo, sinon le grain reste collé à l'écran), débruiteur `set_raytrace_denoise` (oui par défaut : propre dès 8 à 16 échantillons, s'efface vers l'image brute à l'approche du nombre visé), lumières rectangulaires `add_light(RectLight { center, half_u, half_v, color, intensity, two_sided })` (`set_light`, `light`, `lights`, `remove_light` ; visibles à l'image et dans les reflets, ombres douces, 32 au plus, côté éclairé : `half_u` × `half_v`), soleil et ciel `set_sun_intensity`, `set_sun_direction` (`None` : il suit la caméra), `set_sky_intensity`, exposition `set_exposure`, profondeur de champ `set_lens(Some(Lens { radius, focus_distance }))`, `set_raytrace_during_gestures` (tracé aussi pendant les gestes, non par défaut), `raytrace_progress`, `render_with_samples` ; aussi dans `render` et `render_sheet`), `set_render_style_picker` (icône à côté, `RenderStyleChanged`), `set_caption` (texte en haut à gauche, une ou plusieurs lignes, police de l'interface sur fond translucide ; aussi dans `render` et `render_sheet`), `set_banner` (texte centré en haut, annotation : 4 % du plus petit côté de la vue, 18 px au moins (43 px en 1080 × 1920 comme en 1920 × 1080), à la ligne au-delà de 80 % de la largeur, lignes centrées, fond translucide arrondi ; dans tous les styles et dans `render` ; `set_banner_top(Some(f))` pose le haut du cadre à `f` fois la hauteur de la vue, plus bas que le haut (sous la barre d'un lecteur vidéo), `set_banner_max_width(Some(f))` coupe à `f` fois la largeur au lieu de 80 %, toujours centrée, `None` : comme par défaut ; `banner_top`, `banner_max_width`), `set_navigation` (`Default`, ou `SketchUp` : milieu tourne, Maj + milieu ou glisser à droite déplace, double clic du milieu recentre, outils O / H / Z, Maj + Z cadre tout — `set_nav_tool`), `set_view`, `fit_all`, `camera`, `pick`, `render` / `render_sheet` (hors fenêtre, en PNG) — exemple : `cargo run --example vue3d --features view3d` |
| vue 2D (option `view2d`) | `Panel::add_view2d(&doc.plan, \|d\| &mut d.plan, \|d, ev\| …)` ; `view2d::View2d` (dans le document) : plan infini en mm, Y vers le haut ; `set_shapes` (polygones à trous, `EvenOdd` / `NonZero`, remplissage, contour en pixels, `id`), grille adaptative (`show_grid`, `grid_step`), axes infinis (`show_axes`) et échelle graphique (`show_scale_bar`), `set_overlay_lines` (lignes brisées pleines ou en pointillé), `set_overlay_arcs` (rapporteur, rayon en pixels), `set_markers` (poignées, désignées en premier), `pick` (forme et/ou repère, `set_pick_tolerance`), `pixel_size`, `fit_box` / `fit_all` / `fit_box_in`, `render(l, h)` (l'image hors fenêtre, sans GPU, `Image::save_png` ; même centre et même hauteur de plan que la vue à l'écran), `visible_area(l, h)` (la zone du plan en mm), `last_screen_size`, molette = zoom vers le curseur, glisser à droite ou au milieu = déplacer ; évènements `Pressed`, `Picked`, `DoubleClicked`, `Drag`, `Pointer`, `Hovered`, `Key` et `ModifiersChanged` (`set_key_events`, `claim_keys`, `set_nav_keys`), `set_cursor` |
| éléments posés sur une vue 3D ou 2D | `Panel::add_overlay(Corner::BottomLeft, \|p\| { p.add_button("Impression sélective", …).primary(); })`, après `add_view3d` ou `add_view2d` : un panneau ordinaire (boutons, textes, rangées) dans un coin de la vue (`Corner::TopLeft`, `TopRight`, `BottomLeft`, `BottomRight`), à 8 px des bords, décalé de ce que la vue y montre déjà (légende, icônes, échelle, compteur) ; rien s'il est vide. Un clic sur un élément ne va pas à la vue ; entre les éléments et autour, la vue reçoit tout, et un geste commencé dans la vue continue par-dessus |
| discussion avec une IA (option `ia`) | `Panel::add_chat(&doc.chat, \|d\| &mut d.chat, \|d\| system)`, ou `add_chat_with(…, \|h\| { h.add_image_button(…); })` pour des boutons de l'application dans l'en-tête, avant l'engrenage (hauteur fixe de 28 px) ; `ia::Chat` (dans le document) : fil des messages (texte sélectionnable, réponse en flux, Arrêter, Nouvelle discussion), saisie (Entrée envoie, Maj+Entrée va à la ligne), engrenage des réglages (Claude ou ChatGPT, modèle, effort, clé API dans le coffre de Windows, Tester) ; `with_settings_file` (réglages et prix, sans la clé), `send`, `stop`, `clear`, `messages`, `usage` / `session_usage` / `last_usage` (jetons et coût), `header` (« ChatGPT · gpt-5 · 1.22€ », ou « prix ? » qui ouvre les réglages ; détail en info-bulle), `ChatSettings::prices` par modèle en dollars (ceux de Claude par défaut), `currency` / `rate` ou `with_currency("€", taux)` pour l'affichage, `status` (« L'IA réfléchit… 12 s », animation tant que rien n'est écrit), `with_display_filter` (filtre du texte de l'IA à l'affichage seulement), `add_note` (`NoteKind::Info` / `Success` / `Error`, jamais envoyée à l'IA), `send_hidden` (message de l'application, en petit et en gris), `with_log_dir` (journal JSONL par jour de tous les échanges : message, `system` en entier, réponse, fin, jetons, coût, durée ; jamais la clé), `ChatSettings::base_url` (serveur de test), `KeyStore` (autre coffre). Erreurs en clair dans le fil. `TextEditor::line_numbers(false)` pour un texte qui n'est pas du code |

Migration progressive d'une application à `Message` : `Panel::add_legacy`,
`Window::legacy`, `legacy_subscription`, `legacy_first` font passer une vue
d'avant dans un panneau, le temps de la remplacer morceau par morceau.

Exemple complet : `cargo run --example compteur`.

## Les sources sont en Crust

Les fichiers `.rsc` (classes Crust) sont traduits en Rust standard par
`crust-build`, dans `build.rs`. Pour l'application qui utilise RustUI, rien ne
change : l'API est du Rust ordinaire, et `crust-build` vient du dépôt public
[webshaker/crust](https://github.com/webshaker/crust), épinglé à une
révision. Une dépendance git vers RustUI suffit, partout.

## Ce qu'il y a dedans

| module | |
|---|---|
| `menu` | barre de menu et déroulants |
| `context_menu` | le clic droit, rabattu pour rester visible |
| `tree` | arbre repliable, l'état d'ouverture chez l'appelant |
| `layer` | **le rognage GPU** — voir plus bas |
| `separator` | une ligne d'un pixel |
| `modal` | la coquille modale, et les briques de formulaire dedans |
| `colors` | la palette |

## Il ne connaît pas votre application, et c'est ce qui le rend partageable

Chaque widget est générique sur `Message` : c'est le type de l'application qui
l'utilise, et ce crate ne le voit jamais. Il duplique les messages pour les
donner aux boutons, sans jamais regarder dedans — d'où la seule contrainte
qu'il pose, `Message: Clone`.

```rust
use rust_ui::{Menu, MenuItem, menu_bar, menu_dropdown};

let menus = vec![
    Menu::new("Fichier", vec![
        MenuItem::new("Ouvrir...", MonMessage::Ouvrir),
        MenuItem::when("Enregistrer", il_y_a_quelque_chose, MonMessage::Enregistrer),
    ]),
    Menu::new("Aide", vec![MenuItem::new("A propos", MonMessage::APropos)]),
];

menu_bar(&menus, ouvert, MonMessage::BasculerMenu)      // dans la mise en page
menu_dropdown(&menus, ouvert, MonMessage::FermerMenus)  // en calque du stack!
```

Le menu ouvert est un `Option<usize>` — l'indice dans la liste que vous avez
déclarée — et non une énumération : une énumération serait propre à une
application, donc le widget ne serait partageable par aucune autre.

Et les décalages horizontaux des déroulants **se calculent** depuis les
libellés. Ils étaient des constantes écrites à la main dans les deux projets,
et elles avaient déjà divergé (`4 / 75` d'un côté, `4 / 88 / 164` de l'autre)
pour le même besoin.

## `layer` — la pièce la moins évidente et la plus précieuse

En iced 0.13 (non reverifie en 0.14, le calque reste), **un canvas ne rogne pas ce qu'il dessine** : `Frame::with_clip`
ne s'applique qu'aux maillages et `container.clip(true)` ne pose pas de calque
GPU. Une image zoomée déborde donc sur le menu et jusque dans la barre de
titre.

Ce bug a été trouvé **deux fois** dans Robot-Rust — la seconde parce que
personne n'avait relu les notes de la première. C'est exactement ce qu'une
bibliothèque partagée existe pour ne pas payer une troisième fois.

```rust
rust_ui::layer(mon_canvas)
```

## Ce que les widgets ne font pas, et c'est ce qui les rend possibles

Les widgets ne tiennent **aucun état**. Ils ne possèdent pas la boucle de
l'application (seule `Window` la possède, si on la choisit), ne savent pas ce
qu'on affiche, ne décident de rien. Ce n'est qu'un paquet de fonctions qui rendent des `Element`, plus quelques structures pour les décrire.
L'état d'ouverture d'un arbre, le menu déroulé, la sélection : tout cela vit
chez l'appelant.

Ses dépendances : `iced` 0.14 (et ses sous-crates, pour l'éditeur de code ; wgpu 27 pour la vue 3D) et `rfd`
(dialogues de fichier de `Window`). Rien de métier : le jour où quelqu'un en
ajoute une autre, elle se voit dans `Cargo.toml`.

Une exception, acceptée le 2026-11-19 et cantonnée à l'option `ia` (désactivée
par défaut) : `ureq` (HTTPS, rustls), `serde_json` et `keyring` (coffre de
Windows), pour la discussion avec une IA. Sans `ia`, rien de cela n'est compilé.

## Deux conventions

**L'API publique est en anglais**, parce que le crate est partagé et que les
deux projets ne le sont pas dans la même langue. Les commentaires sont en
français.

**Les deux projets doivent compiler la même version d'iced**, sinon leurs types
`Element` sont incompatibles et le message d'erreur ne dit pas pourquoi. Les
*features*, elles, peuvent différer : ce sont deux compilations séparées.

## Pendant le développement

Tant que les widgets bougent, une dépendance git demanderait un commit, un
push et une bascule de révision pour chaque retouche. Le `[patch]` l'évite —
dans `.cargo/config.toml`, qui ne se commite pas :

```toml
[patch."https://github.com/webshaker/RustUI"]
rust_ui = { path = "../RustUI" }
```

On dépend par git, épinglé et reproductible, et on édite en local sans
cérémonie.

### ⚠️ Le `[patch]` contamine le `Cargo.lock`

Quand le `[patch]` est actif, cargo écrit l'entrée `rust_ui` **sans ligne
`source`** — comme s'il s'agissait d'un crate local. Le `Cargo.lock` est
commité ; le `.cargo/config.toml`, non. Sur une machine sans le patch, cargo
lit un lock qui décrit un chemin local qui n'existe pas.

**Ce n'est pas lié aux commits, mais à toute commande qui *résout*.** Avec le
patch actif, `cargo update -p rust_ui` réécrit l'entrée en chemin local :

```
Adding rust_ui v0.1.0 (C:\Users\esobo\Documents\RustUI)
Removing rust_ui v0.1.0 (https://github.com/webshaker/RustUI#b90c8fc5)
```

`cargo generate-lockfile`, l'ajout d'une dépendance ou une montée de version
font pareil. Donc : **écarter `.cargo/config.toml` avant toute résolution
destinée à être commitée**, et non « vérifier avant de commiter » — qui
laisserait passer celle-là.

```sh
mv .cargo/config.toml .cargo/config.toml.off
cargo update -p rust_ui        # ou generate-lockfile, ou cargo add...
mv .cargo/config.toml.off .cargo/config.toml
```

Le lock doit porter la ligne `source` :

```
[[package]]
name = "rust_ui"
source = "git+https://github.com/webshaker/RustUI#<sha>"
```

Trouvé par ThermoSim, qui a hérité d'un lock où la ligne manquait — puis a
montré que la recette de contournement était elle aussi incomplète.
