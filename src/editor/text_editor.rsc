// Adapted from iced_widget 0.13.4 text_editor.rs (MIT, iced contributors), ported to iced 0.14.
// Local extension: persistent debugger line background. Keep upstream editing behavior.
#![allow(dead_code)]
//! Text editors display a multi-line text input for text editing.
//!
//! # Example
//! ```ignore
//! # mod iced { pub mod widget { pub use iced_widget::*; } pub use iced_widget::Renderer; pub use iced_widget::core::*; }
//! # pub type Element<'a, Message> = iced_widget::core::Element<'a, Message, iced_widget::Theme, iced_widget::Renderer>;
//! #
//! use iced::widget::text_editor;
//!
//! struct State {
//!    content: text_editor::Content,
//! }
//!
//! #[derive(Debug, Clone)]
//! enum Message {
//!     Edit(text_editor::Action)
//! }
//!
//! fn view(state: &State) -> Element<'_, Message> {
//!     text_editor(&state.content)
//!         .placeholder("Type something here...")
//!         .on_action(Message::Edit)
//!         .into()
//! }
//!
//! fn update(state: &mut State, message: Message) {
//!     match message {
//!         Message::Edit(action) => {
//!             state.content.perform(action);
//!         }
//!     }
//! }
//! ```

use iced_core::clipboard::{self, Clipboard};
use iced_core::event::{self, Event};
use iced_core::keyboard;
use iced_core::keyboard::key;
use iced_core::layout::{self, Layout};
use iced_core::mouse;
use iced_core::renderer;
use iced_core::text::editor::{Editor as _, Selection as Cursor};

/// Le curseur (ligne, octet dans la ligne), comme `cursor_position` d'iced 0.13.
fn curseur(editeur: &iced_graphics::text::Editor) -> (usize, usize) {
    let c = editeur.cursor();
    (c.position.line, c.position.column)
}
use iced_core::text::highlighter::{self, Highlighter};
use iced_core::text::{self, LineHeight, Text, Wrapping};
use iced_core::time::{Duration, Instant};
use iced_core::widget::operation;
use iced_core::widget::{self, Widget};
use iced_core::window;
use iced_core::{
    Background, Border, Color, Element, Length, Padding, Pixels, Point,
    Rectangle, Shell, Size, SmolStr, Theme, Vector,
};
use std::cell::{Cell, RefCell};
use std::fmt;
use std::ops::DerefMut;
use std::sync::Arc;
pub use text::editor::{Action, Edit, Motion};
use iced_core::alignment;

/// A multi-line text input.
///
/// # Example
/// ```ignore
/// # mod iced { pub mod widget { pub use iced_widget::*; } pub use iced_widget::Renderer; pub use iced_widget::core::*; }
/// # pub type Element<'a, Message> = iced_widget::core::Element<'a, Message, iced_widget::Theme, iced_widget::Renderer>;
/// #
/// use iced::widget::text_editor;
///
/// struct State {
///    content: text_editor::Content,
/// }
///
/// #[derive(Debug, Clone)]
/// enum Message {
///     Edit(text_editor::Action)
/// }
///
/// fn view(state: &State) -> Element<'_, Message> {
///     text_editor(&state.content)
///         .placeholder("Type something here...")
///         .on_action(Message::Edit)
///         .into()
/// }
///
/// fn update(state: &mut State, message: Message) {
///     match message {
///         Message::Edit(action) => {
///             state.content.perform(action);
///         }
///     }
/// }
/// ```
#[allow(missing_debug_implementations)]
pub struct TextEditor<
    'a,
    Highlighter,
    Message,
    Theme = iced::Theme,
    Renderer = iced::Renderer,
> where
    Highlighter: text::Highlighter,
    Theme: Catalog,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    content: &'a Content<Renderer>,
    placeholder: Option<text::Fragment<'a>>,
    font: Option<Renderer::Font>,
    text_size: Option<Pixels>,
    line_height: LineHeight,
    width: Length,
    height: Length,
    padding: Padding,
    wrapping: Wrapping,
    stopped_lines: Vec<usize>,
    numeros: bool,
    class: Theme::Class<'a>,
    key_binding: Option<Box<dyn Fn(KeyPress) -> Option<Binding<Message>> + 'a>>,
    on_edit: Option<Box<dyn Fn(Action) -> Message + 'a>>,
    on_right_click: Option<Box<dyn Fn() -> Message + 'a>>,
    highlighter_settings: Highlighter::Settings,
    highlighter_format: fn(
        &Highlighter::Highlight,
        &Theme,
    ) -> highlighter::Format<Renderer::Font>,
}

impl<'a, Message, Theme, Renderer>
    TextEditor<'a, highlighter::PlainText, Message, Theme, Renderer>
where
    Theme: Catalog,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    /// Creates new [`TextEditor`] with the given [`Content`].
    pub fn new(content: &'a Content<Renderer>) -> Self {
        Self {
            content,
            placeholder: None,
            font: None,
            text_size: None,
            line_height: LineHeight::default(),
            width: Length::Fill,
            height: Length::Shrink,
            padding: Padding::new(5.0),
            wrapping: Wrapping::default(),
            stopped_lines: Vec::new(),
            numeros: true,
            class: Theme::default(),
            key_binding: None,
            on_edit: None,
            on_right_click: None,
            highlighter_settings: (),
            highlighter_format: |_highlight, _theme| {
                highlighter::Format::default()
            },
        }
    }
}

impl<'a, Highlighter, Message, Theme, Renderer>
    TextEditor<'a, Highlighter, Message, Theme, Renderer>
where
    Highlighter: text::Highlighter,
    Theme: Catalog,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    /// Ligne source arretee (base zero), independante du focus et de la selection.
    /// Revient a `stopped_lines` avec zero ou une ligne.
    pub fn stopped_line(mut self, line: Option<usize>) -> Self {
        self.stopped_lines = line.into_iter().collect();
        self
    }

    /// Plusieurs lignes arretees a la fois (base zero ; des fils paralleles),
    /// chacune dessinee comme `stopped_line` : bande jaune fonce, numero jaune.
    /// Remplace les precedentes ; vide : aucune. Pour les faire voir :
    /// `Content::reveal_line`.
    pub fn stopped_lines(mut self, lines: impl IntoIterator<Item = usize>) -> Self {
        self.stopped_lines = lines.into_iter().collect();
        self
    }

    /// Les numeros de ligne dans la marge de gauche (oui par defaut ; non pour
    /// un texte qui n'est pas du code : une bulle de discussion, une note).
    pub fn line_numbers(mut self, on: bool) -> Self {
        self.numeros = on;
        self
    }
    /// Sets the placeholder of the [`TextEditor`].
    pub fn placeholder(
        mut self,
        placeholder: impl text::IntoFragment<'a>,
    ) -> Self {
        self.placeholder = Some(placeholder.into_fragment());
        self
    }

    /// Sets the height of the [`TextEditor`].
    pub fn height(mut self, height: impl Into<Length>) -> Self {
        self.height = height.into();
        self
    }

    /// Sets the width of the [`TextEditor`].
    pub fn width(mut self, width: impl Into<Pixels>) -> Self {
        self.width = Length::from(width.into());
        self
    }

    /// Sets the message that should be produced when some action is performed in
    /// the [`TextEditor`].
    ///
    /// If this method is not called, the [`TextEditor`] will be disabled.
    pub fn on_action(
        mut self,
        on_edit: impl Fn(Action) -> Message + 'a,
    ) -> Self {
        self.on_edit = Some(Box::new(on_edit));
        self
    }

    /// Le message d'un clic droit dans le texte (un menu contextuel). Le
    /// curseur va d'abord a l'endroit clique (une `Action::Click` par
    /// `on_action`), sauf dans la selection, gardee comme dans VS Code ; le
    /// focus vient a l'editeur. Le message suit l'action : l'application y lit
    /// `Content::cursor_position` a jour. Sans `on_action`, rien.
    pub fn on_right_click(mut self, f: impl Fn() -> Message + 'a) -> Self {
        self.on_right_click = Some(Box::new(f));
        self
    }

    /// Sets the [`Font`] of the [`TextEditor`].
    ///
    /// [`Font`]: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>::Font
    pub fn font(mut self, font: impl Into<Renderer::Font>) -> Self {
        self.font = Some(font.into());
        self
    }

    /// Sets the text size of the [`TextEditor`].
    pub fn size(mut self, size: impl Into<Pixels>) -> Self {
        self.text_size = Some(size.into());
        self
    }

    /// Sets the [`text::LineHeight`] of the [`TextEditor`].
    pub fn line_height(
        mut self,
        line_height: impl Into<text::LineHeight>,
    ) -> Self {
        self.line_height = line_height.into();
        self
    }

    /// Sets the [`Padding`] of the [`TextEditor`].
    pub fn padding(mut self, padding: impl Into<Padding>) -> Self {
        self.padding = padding.into();
        self
    }

    /// Sets the [`Wrapping`] strategy of the [`TextEditor`].
    ///
    /// Avec `Wrapping::None`, les longues lignes defilent horizontalement : le
    /// texte suit le curseur, Maj + molette et la molette horizontale le font
    /// glisser, une barre fine (que l'on peut tirer) apparait en bas quand la
    /// plus longue ligne deborde. Les numeros de ligne restent en place.
    pub fn wrapping(mut self, wrapping: Wrapping) -> Self {
        self.wrapping = wrapping;
        self
    }

    /// Highlights the [`TextEditor`] with the given [`Highlighter`] and
    /// a strategy to turn its highlights into some text format.
    pub fn highlight_with<H: text::Highlighter>(
        self,
        settings: H::Settings,
        to_format: fn(
            &H::Highlight,
            &Theme,
        ) -> highlighter::Format<Renderer::Font>,
    ) -> TextEditor<'a, H, Message, Theme, Renderer> {
        TextEditor {
            content: self.content,
            placeholder: self.placeholder,
            font: self.font,
            text_size: self.text_size,
            line_height: self.line_height,
            width: self.width,
            height: self.height,
            padding: self.padding,
            wrapping: self.wrapping,
            stopped_lines: self.stopped_lines,
            numeros: self.numeros,
            class: self.class,
            key_binding: self.key_binding,
            on_edit: self.on_edit,
            on_right_click: self.on_right_click,
            highlighter_settings: settings,
            highlighter_format: to_format,
        }
    }

    /// Sets the closure to produce key bindings on key presses.
    ///
    /// See [`Binding`] for the list of available bindings.
    pub fn key_binding(
        mut self,
        key_binding: impl Fn(KeyPress) -> Option<Binding<Message>> + 'a,
    ) -> Self {
        self.key_binding = Some(Box::new(key_binding));
        self
    }

    /// Sets the style of the [`TextEditor`].
    #[must_use]
    pub fn style(mut self, style: impl Fn(&Theme, Status) -> Style + 'a) -> Self
    where
        Theme::Class<'a>: From<StyleFn<'a, Theme>>,
    {
        self.class = (Box::new(style) as StyleFn<'a, Theme>).into();
        self
    }

    /// Sets the style class of the [`TextEditor`].
    #[must_use]
    pub fn class(mut self, class: impl Into<Theme::Class<'a>>) -> Self {
        self.class = class.into();
        self
    }
}

/// The content of a [`TextEditor`].
pub struct Content<R = iced::Renderer>(RefCell<Internal<R>>)
where
    R: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>;

struct Internal<R>
where
    R: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    editor: R::Editor,
    is_dirty: bool,
}

impl<R> Content<R>
where
    R: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    /// Creates an empty [`Content`].
    pub fn new() -> Self {
        Self::with_text("")
    }

    /// Creates a [`Content`] with the given text.
    pub fn with_text(text: &str) -> Self {
        // `Editor::with_text` d'iced met en forme toutes les lignes (zone sans
        // hauteur), puis la premiere mise en page les refait toutes (taille du
        // texte changee avant la zone) : ~1,7 s + 4 s pour 2 000 lignes en
        // compilation de developpement. Une zone d'un pixel de haut d'abord,
        // le texte colle ensuite : seules les lignes visibles le seront.
        let mut editor = R::Editor::with_text("");
        if !text.is_empty() {
            editor.update(Size::new(1.0, 1.0), iced::Font::DEFAULT, Pixels(1.0), LineHeight::default(), Wrapping::None, &mut highlighter::PlainText);
            editor.perform(Action::Edit(Edit::Paste(Arc::new(text.to_string()))));
            editor.perform(Action::Move(Motion::DocumentStart));
        }
        Self(RefCell::new(Internal { editor, is_dirty: true }))
    }

    /// Performs an [`Action`] on the [`Content`].
    pub fn perform(&mut self, action: Action) {
        let internal = self.0.get_mut();

        internal.editor.perform(action);
        internal.is_dirty = true;
    }

    /// Returns the amount of lines of the [`Content`].
    pub fn line_count(&self) -> usize {
        self.0.borrow().editor.line_count()
    }

    /// Returns the text of the line at the given index, if it exists.
    pub fn line(
        &self,
        index: usize,
    ) -> Option<impl std::ops::Deref<Target = str> + '_> {
        // iced 0.14 : la ligne vient en `Line` (texte et fin de ligne).
        self.0.borrow().editor.line(index).map(|l| l.text.into_owned())
    }

    /// Returns an iterator of the text of the lines in the [`Content`].
    pub fn lines(
        &self,
    ) -> impl Iterator<Item = impl std::ops::Deref<Target = str> + '_> {
        (0..).map(|i| self.line(i)).take_while(Option::is_some).flatten()
    }

    /// Returns the text of the [`Content`].
    ///
    /// Lines are joined with `'\n'`.
    pub fn text(&self) -> String {
        let mut text = self.lines().enumerate().fold(
            String::new(),
            |mut contents, (i, line)| {
                if i > 0 {
                    contents.push('\n');
                }

                contents.push_str(&line);

                contents
            },
        );

        if !text.ends_with('\n') {
            text.push('\n');
        }

        text
    }

    /// Returns the selected text of the [`Content`].
    pub fn selection(&self) -> Option<String> {
        self.0.borrow().editor.copy()
    }

    /// Returns the current cursor position of the [`Content`].
    pub fn cursor_position(&self) -> (usize, usize) {
        curseur(&self.0.borrow().editor)
    }

    /// Fait voir la ligne `line` (base zero) : si elle sort de la vue, le
    /// texte defile pour la mettre au milieu ; deja visible, rien ne bouge. Le
    /// curseur et la selection restent ou ils sont. A appeler quand la ligne a
    /// montrer change (pas a chaque image : entre deux, l'utilisateur fait
    /// defiler librement). Avant le premier affichage (taille inconnue) ou
    /// hors du texte : rien.
    pub fn reveal_line(&mut self, line: usize) {
        let internal = self.0.get_mut();
        let vue = internal.editor.bounds().height;
        let n = defilement_pour_voir(internal.editor.buffer(), vue, line);
        if n != 0 {
            internal.editor.perform(Action::Scroll { lines: n });
            internal.is_dirty = true;
        }
    }
}

impl<Renderer> Default for Content<Renderer>
where
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    fn default() -> Self {
        Self::new()
    }
}

impl<Renderer> fmt::Debug for Content<Renderer>
where
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
    Renderer::Editor: fmt::Debug,
{
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let internal = self.0.borrow();

        f.debug_struct("Content")
            .field("editor", &internal.editor)
            .field("is_dirty", &internal.is_dirty)
            .finish()
    }
}

/// The state of a [`TextEditor`].
#[derive(Debug)]
pub struct State<Highlighter: text::Highlighter> {
    focus: Option<Focus>,
    last_click: Option<mouse::Click>,
    drag_click: Option<mouse::click::Kind>,
    partial_scroll: f32,
    /// Sans retour a la ligne : decalage horizontal du texte, en pixels.
    defile_h: Cell<f32>,
    /// Position du curseur au dernier calcul du decalage : il ne suit le
    /// curseur que quand celui-ci bouge (la molette ne revient pas en arriere).
    curseur_vu: Cell<Option<(usize, usize)>>,
    modifiers: keyboard::Modifiers,
    /// Glisser de la barre horizontale : (x de la souris, decalage) au debut.
    barre: Option<(f32, f32)>,
    /// Glisser de la barre verticale : (y de la souris, haut de la vue) au
    /// debut, et le haut de la vue attendu apres les defilements demandes.
    barre_v: Option<(f32, f32, f32)>,
    highlighter: RefCell<Highlighter>,
    highlighter_settings: Highlighter::Settings,
    highlighter_format_address: usize,
}

#[derive(Debug, Clone, Copy)]
class Focus {
    updated_at: Instant,
    now: Instant,
    is_window_focused: bool,

    const CURSOR_BLINK_INTERVAL_MILLIS: u128 = 500;

    fn now() -> Self {
        let now = Instant::now();

        Self {
            updated_at: now,
            now,
            is_window_focused: true,
        }
    }

    fn is_cursor_visible(&self) -> bool {
        self.is_window_focused
            && ((self.now - self.updated_at).as_millis()
                / Self::CURSOR_BLINK_INTERVAL_MILLIS)
                % 2
                == 0
    }
}

impl<Highlighter: text::Highlighter> State<Highlighter> {
    /// Returns whether the [`TextEditor`] is currently focused or not.
    pub fn is_focused(&self) -> bool {
        self.focus.is_some()
    }
}

impl<Highlighter: text::Highlighter> operation::Focusable
    for State<Highlighter>
{
    fn is_focused(&self) -> bool {
        self.focus.is_some()
    }

    fn focus(&mut self) {
        self.focus = Some(Focus::now());
    }

    fn unfocus(&mut self) {
        self.focus = None;
    }
}

impl<'a, Highlighter, Message, Theme, Renderer> TextEditor<'a, Highlighter, Message, Theme, Renderer>
where
    Highlighter: text::Highlighter,
    Theme: Catalog,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    /// La reaction a un evenement, dans la forme d'iced 0.13 (evenement par
    /// valeur, statut rendu) : `update` la traduit.
    #[allow(clippy::too_many_arguments)]
    fn reagir(
        &mut self,
        tree: &mut widget::Tree,
        event: Event,
        layout: Layout<'_>,
        cursor: mouse::Cursor,
        _renderer: &Renderer,
        clipboard: &mut dyn Clipboard,
        shell: &mut Shell<'_, Message>,
        _viewport: &Rectangle,
    ) -> event::Status {
        let Some(on_edit) = self.on_edit.as_ref() else {
            return event::Status::Ignored;
        };

        let state = tree.state.downcast_mut::<State<Highlighter>>();

        match event {
            Event::Window(window::Event::Unfocused) => {
                if let Some(focus) = &mut state.focus {
                    focus.is_window_focused = false;
                }
            }
            Event::Window(window::Event::Focused) => {
                if let Some(focus) = &mut state.focus {
                    focus.is_window_focused = true;
                    focus.updated_at = Instant::now();

                    shell.request_redraw();
                }
            }
            Event::Window(window::Event::RedrawRequested(now)) => {
                if let Some(focus) = &mut state.focus {
                    if focus.is_window_focused {
                        focus.now = now;

                        let millis_until_redraw =
                            Focus::CURSOR_BLINK_INTERVAL_MILLIS
                                - (now - focus.updated_at).as_millis()
                                    % Focus::CURSOR_BLINK_INTERVAL_MILLIS;

                        shell.request_redraw_at(
                            now + Duration::from_millis(
                                millis_until_redraw as u64,
                            ),
                        );
                    }
                }
            }
            _ => {}
        }

        if let Event::Keyboard(keyboard::Event::ModifiersChanged(m)) = event {
            state.modifiers = m;
        }

        // Les barres : horizontale (sans retour a la ligne) et verticale.
        let horizontal = self.wrapping == Wrapping::None;
        let text_bounds = layout.bounds().shrink(self.padding);
        let (dx, contenu, hauteur, dy, ligne) = {
            let internal = self.content.0.borrow();
            let buffer = internal.editor.buffer();
            let dx = if horizontal { defilement_h(state, buffer, curseur(&internal.editor), text_bounds.width) } else { 0.0 };
            let (hauteur, dy) = hauteur_contenu(buffer);
            (dx, largeur_contenu(buffer), hauteur, dy, buffer.metrics().line_height)
        };
        let (bh, bv) = barres(text_bounds, horizontal, contenu, dx, hauteur, dy);

        // Barre verticale : glisser le pouce, ou cliquer la piste pour sauter.
        // Le defilement passe par `Action::Scroll`, comme la molette, en
        // lignes entieres comptees depuis la derniere demande (plusieurs
        // mouvements avant que l'application ne les applique s'additionnent juste).
        if ligne > 0.0 {
            let max = (hauteur - text_bounds.height).max(0.0);
            let lignes = |cible: f32, attendu: f32| ((cible.clamp(0.0, max) - attendu) / ligne).round() as i32;
            match event {
                Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)) => {
                    if let (Some(p), Some((piste, pouce))) = (cursor.position(), bv)
                        && piste.contains(p)
                    {
                        let cible = if pouce.contains(p) {
                            dy
                        } else {
                            // Hors du pouce : il vient sous la souris.
                            (p.y - piste.y - pouce.height * 0.5) / (piste.height - pouce.height).max(1.0) * max
                        };
                        let n = lignes(cible, dy);
                        if n != 0 {
                            shell.publish(on_edit(Action::Scroll { lines: n }));
                        }
                        state.barre_v = Some((p.y, cible.clamp(0.0, max), dy + n as f32 * ligne));
                        return event::Status::Captured;
                    }
                }
                Event::Mouse(mouse::Event::CursorMoved { position }) => {
                    if let (Some((y0, d0, attendu)), Some((piste, pouce))) = (state.barre_v, bv) {
                        let cible = d0 + (position.y - y0) * max / (piste.height - pouce.height).max(1.0);
                        let n = lignes(cible, attendu);
                        if n != 0 {
                            shell.publish(on_edit(Action::Scroll { lines: n }));
                            state.barre_v = Some((y0, d0, attendu + n as f32 * ligne));
                        }
                        return event::Status::Captured;
                    }
                }
                Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)) if state.barre_v.is_some() => {
                    state.barre_v = None;
                    return event::Status::Captured;
                }
                _ => {}
            }
        }

        // Sans retour a la ligne : molette horizontale, Maj + molette et barre.
        if horizontal {
            let mut fixer = |state: &mut State<Highlighter>, d: f32| {
                state.defile_h.set(d.clamp(0.0, (contenu - text_bounds.width).max(0.0)));
                shell.request_redraw();
            };
            match event {
                Event::Mouse(mouse::Event::WheelScrolled { delta }) if cursor.is_over(layout.bounds()) => {
                    let (x, y, pas) = match delta {
                        mouse::ScrollDelta::Lines { x, y } => (x, y, 60.0),
                        mouse::ScrollDelta::Pixels { x, y } => (x, y, 1.0),
                    };
                    let mouvement = if state.modifiers.shift() && x == 0.0 { y } else { x };
                    if mouvement != 0.0 {
                        fixer(state, dx - mouvement * pas);
                        return event::Status::Captured;
                    }
                }
                Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)) => {
                    if let (Some(p), Some((piste, pouce))) = (cursor.position(), bh)
                        && piste.contains(p)
                    {
                        let debut = if pouce.contains(p) {
                            dx
                        } else {
                            // Hors du pouce : il vient sous la souris.
                            let d = (p.x - piste.x - pouce.width * 0.5) / (piste.width - pouce.width).max(1.0)
                                * (contenu - piste.width);
                            fixer(state, d);
                            state.defile_h.get()
                        };
                        state.barre = Some((p.x, debut));
                        return event::Status::Captured;
                    }
                }
                Event::Mouse(mouse::Event::CursorMoved { position }) => {
                    if let (Some((x0, d0)), Some((piste, pouce))) = (state.barre, bh) {
                        let d = d0 + (position.x - x0) * (contenu - piste.width) / (piste.width - pouce.width).max(1.0);
                        fixer(state, d);
                        return event::Status::Captured;
                    }
                }
                Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)) if state.barre.is_some() => {
                    state.barre = None;
                    return event::Status::Captured;
                }
                _ => {}
            }
        }

        // Clic droit (avec `on_right_click`) : le curseur sous la souris, sauf
        // dans la selection ; le focus ; puis le message de l'application.
        if let Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Right)) = event
            && let Some(on_right_click) = self.on_right_click.as_ref()
            && let Some(p) = cursor.position()
            && layout.bounds().contains(p)
        {
            if [bh, bv].into_iter().flatten().any(|(piste, _)| piste.contains(p)) {
                return event::Status::Captured;
            }
            let p = p - (text_bounds.position() - Point::ORIGIN) + Vector::new(dx, 0.0);
            let dans_la_selection = match self.content.0.borrow().editor.selection() {
                Cursor::Range(zones) => zones.iter().any(|z| z.contains(p)),
                Cursor::Caret(_) => false,
            };
            if !dans_la_selection {
                shell.publish(on_edit(Action::Click(p)));
            }
            state.focus = Some(Focus::now());
            state.last_click = None;
            state.drag_click = None;
            shell.publish(on_right_click());
            return event::Status::Captured;
        }

        let Some(update) = Update::from_event(
            event,
            state,
            layout.bounds(),
            self.padding,
            cursor,
            self.key_binding.as_deref(),
            horizontal,
        ) else {
            return event::Status::Ignored;
        };
        let decale = |p: Point| p + Vector::new(dx, 0.0);

        match update {
            Update::Click(click) => {
                let action = match click.kind() {
                    mouse::click::Kind::Single => {
                        Action::Click(decale(click.position()))
                    }
                    mouse::click::Kind::Double => Action::SelectWord,
                    mouse::click::Kind::Triple => Action::SelectLine,
                };

                state.focus = Some(Focus::now());
                state.last_click = Some(click);
                state.drag_click = Some(click.kind());

                shell.publish(on_edit(action));
            }
            // Comme iced : ni le glisser, ni le relachement, ni la perte du
            // focus ne sont pris ; sinon un bouton place apres l'editeur
            // (meme colonne) ne verrait pas son relachement.
            Update::Drag(position) => {
                shell.publish(on_edit(Action::Drag(decale(position))));
                return event::Status::Ignored;
            }
            Update::Release => {
                state.drag_click = None;
                return event::Status::Ignored;
            }
            Update::Scroll(lines) => {
                let bounds = self.content.0.borrow().editor.bounds();

                if bounds.height >= i32::MAX as f32 {
                    return event::Status::Ignored;
                }

                let lines = lines + state.partial_scroll;
                state.partial_scroll = lines.fract();

                shell.publish(on_edit(Action::Scroll {
                    lines: lines as i32,
                }));
            }
            Update::Binding(binding) => {
                fn apply_binding<
                    H: text::Highlighter,
                    R: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
                    Message,
                >(
                    binding: Binding<Message>,
                    content: &Content<R>,
                    state: &mut State<H>,
                    on_edit: &dyn Fn(Action) -> Message,
                    clipboard: &mut dyn Clipboard,
                    shell: &mut Shell<'_, Message>,
                ) {
                    let mut publish = |action| shell.publish(on_edit(action));

                    match binding {
                        Binding::Unfocus => {
                            state.focus = None;
                            state.drag_click = None;
                        }
                        Binding::Copy => {
                            if let Some(selection) = content.selection() {
                                clipboard.write(
                                    clipboard::Kind::Standard,
                                    selection,
                                );
                            }
                        }
                        Binding::Cut => {
                            if let Some(selection) = content.selection() {
                                clipboard.write(
                                    clipboard::Kind::Standard,
                                    selection,
                                );

                                publish(Action::Edit(Edit::Delete));
                            }
                        }
                        Binding::Paste => {
                            if let Some(contents) =
                                clipboard.read(clipboard::Kind::Standard)
                            {
                                publish(Action::Edit(Edit::Paste(Arc::new(
                                    contents,
                                ))));
                            }
                        }
                        Binding::Move(motion) => {
                            publish(Action::Move(motion));
                        }
                        Binding::Select(motion) => {
                            publish(Action::Select(motion));
                        }
                        Binding::SelectWord => {
                            publish(Action::SelectWord);
                        }
                        Binding::SelectLine => {
                            publish(Action::SelectLine);
                        }
                        Binding::SelectAll => {
                            publish(Action::SelectAll);
                        }
                        Binding::Insert(c) => {
                            publish(Action::Edit(Edit::Insert(c)));
                        }
                        Binding::Enter => {
                            publish(Action::Edit(Edit::Enter));
                        }
                        Binding::Backspace => {
                            publish(Action::Edit(Edit::Backspace));
                        }
                        Binding::Delete => {
                            publish(Action::Edit(Edit::Delete));
                        }
                        Binding::Sequence(sequence) => {
                            for binding in sequence {
                                apply_binding(
                                    binding, content, state, on_edit,
                                    clipboard, shell,
                                );
                            }
                        }
                        Binding::Custom(message) => {
                            shell.publish(message);
                        }
                    }
                }

                let lache = matches!(binding, Binding::Unfocus);
                apply_binding(
                    binding,
                    self.content,
                    state,
                    on_edit,
                    clipboard,
                    shell,
                );

                if let Some(focus) = &mut state.focus {
                    focus.updated_at = Instant::now();
                }
                if lache {
                    return event::Status::Ignored;
                }
            }
        }

        event::Status::Captured
    }
}

impl<'a, Highlighter, Message, Theme, Renderer> Widget<Message, Theme, Renderer>
    for TextEditor<'a, Highlighter, Message, Theme, Renderer>
where
    Highlighter: text::Highlighter,
    Theme: Catalog,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    fn tag(&self) -> widget::tree::Tag {
        widget::tree::Tag::of::<State<Highlighter>>()
    }

    fn state(&self) -> widget::tree::State {
        widget::tree::State::new(State {
            focus: None,
            last_click: None,
            drag_click: None,
            partial_scroll: 0.0,
            defile_h: Cell::new(0.0),
            curseur_vu: Cell::new(None),
            modifiers: keyboard::Modifiers::default(),
            barre: None,
            barre_v: None,
            highlighter: RefCell::new(Highlighter::new(
                &self.highlighter_settings,
            )),
            highlighter_settings: self.highlighter_settings.clone(),
            highlighter_format_address: self.highlighter_format as usize,
        })
    }

    fn size(&self) -> Size<Length> {
        Size {
            width: self.width,
            height: self.height,
        }
    }

    fn layout(
        &mut self,
        tree: &mut widget::Tree,
        renderer: &Renderer,
        limits: &layout::Limits,
    ) -> layout::Node {
        let mut internal = self.content.0.borrow_mut();
        let state = tree.state.downcast_mut::<State<Highlighter>>();

        if state.highlighter_format_address != self.highlighter_format as usize
        {
            state.highlighter.borrow_mut().change_line(0);

            state.highlighter_format_address = self.highlighter_format as usize;
        }

        if state.highlighter_settings != self.highlighter_settings {
            state
                .highlighter
                .borrow_mut()
                .update(&self.highlighter_settings);

            state.highlighter_settings = self.highlighter_settings.clone();
        }

        let limits = limits.width(self.width).height(self.height);

        internal.editor.update(
            limits.shrink(self.padding).max(),
            self.font.unwrap_or_else(|| renderer.default_font()),
            self.text_size.unwrap_or_else(|| renderer.default_size()),
            self.line_height,
            self.wrapping,
            state.highlighter.borrow_mut().deref_mut(),
        );

        match self.height {
            Length::Fill | Length::FillPortion(_) | Length::Fixed(_) => {
                layout::Node::new(limits.max())
            }
            Length::Shrink => {
                let min_bounds = internal.editor.min_bounds();

                layout::Node::new(
                    limits
                        .height(min_bounds.height)
                        .max()
                        .expand(Size::new(0.0, self.padding.y())),
                )
            }
        }
    }

    fn update(
        &mut self,
        tree: &mut widget::Tree,
        event: &Event,
        layout: Layout<'_>,
        cursor: mouse::Cursor,
        renderer: &Renderer,
        clipboard: &mut dyn Clipboard,
        shell: &mut Shell<'_, Message>,
        viewport: &Rectangle,
    ) {
        if self.reagir(tree, event.clone(), layout, cursor, renderer, clipboard, shell, viewport) == event::Status::Captured {
            shell.capture_event();
        }
    }

    fn draw(
        &self,
        tree: &widget::Tree,
        renderer: &mut Renderer,
        theme: &Theme,
        _defaults: &renderer::Style,
        layout: Layout<'_>,
        cursor: mouse::Cursor,
        _viewport: &Rectangle,
    ) {
        let bounds = layout.bounds();

        let mut internal = self.content.0.borrow_mut();
        let state = tree.state.downcast_ref::<State<Highlighter>>();

        let font = self.font.unwrap_or_else(|| renderer.default_font());

        internal.editor.highlight(
            font,
            state.highlighter.borrow_mut().deref_mut(),
            |highlight| (self.highlighter_format)(highlight, theme),
        );

        let is_disabled = self.on_edit.is_none();
        let is_mouse_over = cursor.is_over(bounds);

        let status = if is_disabled {
            Status::Disabled
        } else if state.focus.is_some() {
            Status::Focused
        } else if is_mouse_over {
            Status::Hovered
        } else {
            Status::Active
        };

        let style = theme.style(&self.class, status);

        renderer.fill_quad(
            renderer::Quad {
                bounds,
                border: style.border,
                ..renderer::Quad::default()
            },
            style.background,
        );

        let text_bounds = bounds.shrink(self.padding);
        let horizontal = self.wrapping == Wrapping::None;
        let dx = if horizontal {
            defilement_h(state, internal.editor.buffer(), curseur(&internal.editor), text_bounds.width)
        } else {
            0.0
        };

        // Numeros des lignes source, alignes sur le meme buffer que le texte.
        // Un repli visuel ne cree pas un nouveau numero.
        let mut precedente = None;
        for run in internal.editor.buffer().layout_runs().filter(|_| self.numeros) {
            if precedente == Some(run.line_i) { continue; }
            precedente = Some(run.line_i);
            renderer.fill_text(Text {
                content: (run.line_i + 1).to_string(),
                bounds: Size::new((self.padding.left - 12.0).max(0.0), run.line_height),
                size: self.text_size.unwrap_or_else(|| renderer.default_size()),
                line_height: self.line_height, font,
                align_x: alignment::Horizontal::Right.into(),
                align_y: alignment::Vertical::Top,
                shaping: text::Shaping::Basic, wrapping: Wrapping::None,
            // Aligne a droite : iced place le BORD DROIT du texte au point donne.
            }, Point::new(bounds.x + self.padding.left - 10.0, text_bounds.y + run.line_top),
                if self.stopped_lines.contains(&run.line_i) { Color::from_rgb(1.0,0.82,0.2) } else { Color::from_rgb(0.50,0.52,0.55) }, bounds);
        }

        // Les positions viennent du meme buffer que le texte : retours a la
        // ligne, defilement et redimensionnement restent synchronises.
        for &line in &self.stopped_lines {
            for bounds in stopped_regions(&internal.editor, line, text_bounds) {
                renderer.fill_quad(renderer::Quad { bounds, ..Default::default() },
                    Color::from_rgb(0.42, 0.34, 0.08));
            }
        }
        if internal.editor.is_empty() {
            if let Some(placeholder) = self.placeholder.clone() {
                renderer.fill_text(
                    Text {
                        content: placeholder.into_owned(),
                        bounds: text_bounds.size(),
                        size: self
                            .text_size
                            .unwrap_or_else(|| renderer.default_size()),
                        line_height: self.line_height,
                        font,
                        align_x: alignment::Horizontal::Left.into(),
                        align_y: alignment::Vertical::Top,
                        shaping: text::Shaping::Advanced,
                        wrapping: self.wrapping,
                    },
                    text_bounds.position(),
                    style.placeholder,
                    text_bounds,
                );
            }
        } else {
            renderer.fill_editor(
                &internal.editor,
                text_bounds.position() - Vector::new(dx, 0.0),
                style.value,
                text_bounds,
            );
        }

        let translation = text_bounds.position() - Point::ORIGIN - Vector::new(dx, 0.0);

        // La selection se voit aussi sans le focus (une recherche dont le
        // champ a le focus selectionne le texte trouve), dans une teinte
        // attenuee ; le curseur clignotant, lui, seulement avec le focus.
        let focus = state.focus.as_ref();
        {
            match internal.editor.selection() {
                Cursor::Caret(position) if focus.is_some_and(|f| f.is_cursor_visible()) => {
                    let cursor =
                        Rectangle::new(
                            position + translation,
                            Size::new(
                                1.0,
                                self.line_height
                                    .to_absolute(self.text_size.unwrap_or_else(
                                        || renderer.default_size(),
                                    ))
                                    .into(),
                            ),
                        );

                    if let Some(clipped_cursor) =
                        text_bounds.intersection(&cursor)
                    {
                        renderer.fill_quad(
                            renderer::Quad {
                                bounds: clipped_cursor,
                                ..renderer::Quad::default()
                            },
                            style.value,
                        );
                    }
                }
                Cursor::Range(ranges) => {
                    for range in ranges.into_iter().filter_map(|range| {
                        text_bounds.intersection(&(range + translation))
                    }) {
                        renderer.fill_quad(
                            renderer::Quad {
                                bounds: range,
                                ..renderer::Quad::default()
                            },
                            selection_sans_focus(style.selection, focus.is_some()),
                        );
                    }
                }
                Cursor::Caret(_) => {}
            }
        }

        // Barres fines : horizontale quand la plus longue ligne deborde,
        // verticale quand le texte depasse la hauteur.
        let buffer = internal.editor.buffer();
        let (hauteur, dy) = hauteur_contenu(buffer);
        let (bh, bv) = barres(text_bounds, horizontal, largeur_contenu(buffer), dx, hauteur, dy);
        for (barre, glisse) in [(bh, state.barre.is_some()), (bv, state.barre_v.is_some())] {
            let Some((piste, pouce)) = barre else { continue };
            let arrondi = Border { radius: 3.0.into(), ..Border::default() };
            let mut c = style.value;
            c.a *= 0.12;
            renderer.fill_quad(renderer::Quad { bounds: piste, border: arrondi, ..Default::default() }, c);
            c.a = style.value.a * if glisse { 0.55 } else { 0.35 };
            renderer.fill_quad(renderer::Quad { bounds: pouce, border: arrondi, ..Default::default() }, c);
        }
    }

    fn mouse_interaction(
        &self,
        tree: &widget::Tree,
        layout: Layout<'_>,
        cursor: mouse::Cursor,
        _viewport: &Rectangle,
        _renderer: &Renderer,
    ) -> mouse::Interaction {
        let is_disabled = self.on_edit.is_none();

        // Sur une barre, ou en la glissant : la fleche.
        {
            let state = tree.state.downcast_ref::<State<Highlighter>>();
            if state.barre.is_some() || state.barre_v.is_some() {
                return mouse::Interaction::default();
            }
            let text_bounds = layout.bounds().shrink(self.padding);
            let internal = self.content.0.borrow();
            let buffer = internal.editor.buffer();
            let (hauteur, dy) = hauteur_contenu(buffer);
            let (bh, bv) = barres(text_bounds, self.wrapping == Wrapping::None, largeur_contenu(buffer), state.defile_h.get(), hauteur, dy);
            if let Some(p) = cursor.position()
                && [bh, bv].into_iter().flatten().any(|(piste, _)| piste.contains(p))
            {
                return mouse::Interaction::default();
            }
        }

        if cursor.is_over(layout.bounds()) {
            if is_disabled {
                mouse::Interaction::NotAllowed
            } else {
                mouse::Interaction::Text
            }
        } else {
            mouse::Interaction::default()
        }
    }

    fn operate(
        &mut self,
        tree: &mut widget::Tree,
        layout: Layout<'_>,
        _renderer: &Renderer,
        operation: &mut dyn widget::Operation,
    ) {
        let state = tree.state.downcast_mut::<State<Highlighter>>();

        operation.focusable(None, layout.bounds(), state);
    }
}

impl<'a, Highlighter, Message, Theme, Renderer>
    From<TextEditor<'a, Highlighter, Message, Theme, Renderer>>
    for Element<'a, Message, Theme, Renderer>
where
    Highlighter: text::Highlighter,
    Message: 'a,
    Theme: Catalog + 'a,
    Renderer: text::Renderer<Font = iced::Font, Editor = iced_graphics::text::Editor>,
{
    fn from(
        text_editor: TextEditor<'a, Highlighter, Message, Theme, Renderer>,
    ) -> Self {
        Self::new(text_editor)
    }
}

/// A binding to an action in the [`TextEditor`].
#[derive(Debug, Clone, PartialEq)]
pub enum Binding<Message> {
    /// Unfocus the [`TextEditor`].
    Unfocus,
    /// Copy the selection of the [`TextEditor`].
    Copy,
    /// Cut the selection of the [`TextEditor`].
    Cut,
    /// Paste the clipboard contents in the [`TextEditor`].
    Paste,
    /// Apply a [`Motion`].
    Move(Motion),
    /// Select text with a given [`Motion`].
    Select(Motion),
    /// Select the word at the current cursor.
    SelectWord,
    /// Select the line at the current cursor.
    SelectLine,
    /// Select the entire buffer.
    SelectAll,
    /// Insert the given character.
    Insert(char),
    /// Break the current line.
    Enter,
    /// Delete the previous character.
    Backspace,
    /// Delete the next character.
    Delete,
    /// A sequence of bindings to execute.
    Sequence(Vec<Self>),
    /// Produce the given message.
    Custom(Message),
}

/// A key press.
#[derive(Debug, Clone, PartialEq, Eq)]
pub class KeyPress {
    /// The key pressed.
    pub key: keyboard::Key,
    /// The state of the keyboard modifiers.
    pub modifiers: keyboard::Modifiers,
    /// The text produced by the key press.
    pub text: Option<SmolStr>,
    /// The current [`Status`] of the [`TextEditor`].
    pub status: Status,
}

impl<Message> Binding<Message> {
    /// Returns the default [`Binding`] for the given key press.
    pub fn from_key_press(event: KeyPress) -> Option<Self> {
        let KeyPress {
            key,
            modifiers,
            text,
            status,
        } = event;

        if status != Status::Focused {
            return None;
        }

        match key.as_ref() {
            keyboard::Key::Named(key::Named::Enter) => Some(Self::Enter),
            keyboard::Key::Named(key::Named::Backspace) => {
                Some(Self::Backspace)
            }
            keyboard::Key::Named(key::Named::Delete) if text.is_none() => {
                Some(Self::Delete)
            }
            keyboard::Key::Named(key::Named::Escape) => Some(Self::Unfocus),
            keyboard::Key::Character("c") if modifiers.command() => {
                Some(Self::Copy)
            }
            keyboard::Key::Character("x") if modifiers.command() => {
                Some(Self::Cut)
            }
            keyboard::Key::Character("v")
                if modifiers.command() && !modifiers.alt() =>
            {
                Some(Self::Paste)
            }
            keyboard::Key::Character("a") if modifiers.command() => {
                Some(Self::SelectAll)
            }
            _ => {
                if let Some(text) = text {
                    let c = text.chars().find(|c| !c.is_control())?;

                    Some(Self::Insert(c))
                } else if let keyboard::Key::Named(named_key) = key.as_ref() {
                    let motion = motion(named_key)?;

                    let motion = if modifiers.macos_command() {
                        match motion {
                            Motion::Left => Motion::Home,
                            Motion::Right => Motion::End,
                            _ => motion,
                        }
                    } else {
                        motion
                    };

                    let motion = if modifiers.jump() {
                        motion.widen()
                    } else {
                        motion
                    };

                    Some(if modifiers.shift() {
                        Self::Select(motion)
                    } else {
                        Self::Move(motion)
                    })
                } else {
                    None
                }
            }
        }
    }
}

enum Update<Message> {
    Click(mouse::Click),
    Drag(Point),
    Release,
    Scroll(f32),
    Binding(Binding<Message>),
}

impl<Message> Update<Message> {
    fn from_event<H: Highlighter>(
        event: Event,
        state: &State<H>,
        bounds: Rectangle,
        padding: Padding,
        cursor: mouse::Cursor,
        key_binding: Option<&dyn Fn(KeyPress) -> Option<Binding<Message>>>,
        horizontal: bool,
    ) -> Option<Self> {
        let binding = |binding| Some(Update::Binding(binding));

        match event {
            Event::Mouse(event) => match event {
                mouse::Event::ButtonPressed(mouse::Button::Left) => {
                    if let Some(cursor_position) = cursor.position_in(bounds) {
                        let cursor_position = cursor_position
                            - Vector::new(padding.left, padding.top);

                        let click = mouse::Click::new(
                            cursor_position,
                            mouse::Button::Left,
                            state.last_click,
                        );

                        Some(Update::Click(click))
                    } else if state.focus.is_some() {
                        binding(Binding::Unfocus)
                    } else {
                        None
                    }
                }
                mouse::Event::ButtonReleased(mouse::Button::Left) => {
                    Some(Update::Release)
                }
                mouse::Event::CursorMoved { .. } => match state.drag_click {
                    Some(mouse::click::Kind::Single) => {
                        let cursor_position = if horizontal {
                            // Au-dela des bords gauche et droit, la selection
                            // continue et le texte defile pour la suivre.
                            let p = cursor.position()?;
                            if p.y < bounds.y || p.y > bounds.y + bounds.height {
                                return None;
                            }
                            Point::new(p.x - bounds.x, p.y - bounds.y)
                        } else {
                            cursor.position_in(bounds)?
                        } - Vector::new(padding.left, padding.top);

                        Some(Update::Drag(cursor_position))
                    }
                    _ => None,
                },
                mouse::Event::WheelScrolled { delta }
                    if cursor.is_over(bounds) =>
                {
                    Some(Update::Scroll(match delta {
                        mouse::ScrollDelta::Lines { y, .. } => {
                            if y.abs() > 0.0 {
                                y.signum() * -(y.abs() * 4.0).max(1.0)
                            } else {
                                0.0
                            }
                        }
                        mouse::ScrollDelta::Pixels { y, .. } => -y / 4.0,
                    }))
                }
                _ => None,
            },
            Event::Keyboard(keyboard::Event::KeyPressed {
                key,
                modifiers,
                text,
                ..
            }) => {
                let status = if state.focus.is_some() {
                    Status::Focused
                } else {
                    Status::Active
                };

                let key_press = KeyPress {
                    key,
                    modifiers,
                    text,
                    status,
                };

                if let Some(key_binding) = key_binding {
                    key_binding(key_press)
                } else {
                    Binding::from_key_press(key_press)
                }
                .map(Self::Binding)
            }
            _ => None,
        }
    }
}

fn motion(key: key::Named) -> Option<Motion> {
    match key {
        key::Named::ArrowLeft => Some(Motion::Left),
        key::Named::ArrowRight => Some(Motion::Right),
        key::Named::ArrowUp => Some(Motion::Up),
        key::Named::ArrowDown => Some(Motion::Down),
        key::Named::Home => Some(Motion::Home),
        key::Named::End => Some(Motion::End),
        key::Named::PageUp => Some(Motion::PageUp),
        key::Named::PageDown => Some(Motion::PageDown),
        _ => None,
    }
}

/// The possible status of a [`TextEditor`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// The [`TextEditor`] can be interacted with.
    Active,
    /// The [`TextEditor`] is being hovered.
    Hovered,
    /// The [`TextEditor`] is focused.
    Focused,
    /// The [`TextEditor`] cannot be interacted with.
    Disabled,
}

/// The appearance of a text input.
#[derive(Debug, Clone, Copy)]
pub class Style {
    /// The [`Background`] of the text input.
    pub background: Background,
    /// The [`Border`] of the text input.
    pub border: Border,
    /// The [`Color`] of the icon of the text input.
    pub icon: Color,
    /// The [`Color`] of the placeholder of the text input.
    pub placeholder: Color,
    /// The [`Color`] of the value of the text input.
    pub value: Color,
    /// The [`Color`] of the selection of the text input.
    pub selection: Color,
}

/// The theme catalog of a [`TextEditor`].
pub trait Catalog {
    /// The item class of the [`Catalog`].
    type Class<'a>;

    /// The default class produced by the [`Catalog`].
    fn default<'a>() -> Self::Class<'a>;

    /// The [`Style`] of a class with the given status.
    fn style(&self, class: &Self::Class<'_>, status: Status) -> Style;
}

/// A styling function for a [`TextEditor`].
pub type StyleFn<'a, Theme> = Box<dyn Fn(&Theme, Status) -> Style + 'a>;

impl Catalog for Theme {
    type Class<'a> = StyleFn<'a, Self>;

    fn default<'a>() -> Self::Class<'a> {
        Box::new(default)
    }

    fn style(&self, class: &Self::Class<'_>, status: Status) -> Style {
        class(self, status)
    }
}

/// The default style of a [`TextEditor`].
pub fn default(theme: &Theme, status: Status) -> Style {
    let palette = theme.extended_palette();

    let active = Style {
        background: Background::Color(palette.background.base.color),
        border: Border {
            radius: 2.0.into(),
            width: 1.0,
            color: palette.background.strong.color,
        },
        icon: palette.background.weak.text,
        placeholder: palette.background.strong.color,
        value: palette.background.base.text,
        selection: palette.primary.weak.color,
    };

    match status {
        Status::Active => active,
        Status::Hovered => Style {
            border: Border {
                color: palette.background.base.text,
                ..active.border
            },
            ..active
        },
        Status::Focused => Style {
            border: Border {
                color: palette.primary.strong.color,
                ..active.border
            },
            ..active
        },
        Status::Disabled => Style {
            background: Background::Color(palette.background.weak.color),
            value: active.placeholder,
            ..active
        },
    }
}

/// Marge a droite de la plus longue ligne, pour y voir le curseur.
const MARGE_H: f32 = 8.0;

/// Largeur du texte sans retour a la ligne : la plus longue ligne deja mise en
/// page (celles qu'on a vues), plus la marge.
fn largeur_contenu(buffer: &iced_graphics::text::cosmic_text::Buffer) -> f32 {
    buffer.lines.iter().filter_map(|l| l.layout_opt()).flatten().map(|l| l.w).fold(0.0, f32::max) + MARGE_H
}

/// Abscisse du curseur (`ligne`, `index`) dans le texte, si sa ligne est mise en page.
fn caret_x(buffer: &iced_graphics::text::cosmic_text::Buffer, (ligne, index): (usize, usize)) -> Option<f32> {
    let lignes = buffer.lines.get(ligne)?.layout_opt()?;
    for l in lignes {
        if let Some(g) = l.glyphs.iter().find(|g| g.end > index) {
            return Some(if g.start >= index { g.x } else { g.x + g.w });
        }
    }
    Some(lignes.last().map_or(0.0, |l| l.w))
}

/// Le decalage horizontal pour une zone de texte de `largeur` : il suit le
/// curseur quand celui-ci a bouge depuis la derniere fois, et reste dans le texte.
fn defilement_h<H: text::Highlighter>(
    state: &State<H>,
    buffer: &iced_graphics::text::cosmic_text::Buffer,
    curseur: (usize, usize),
    largeur: f32,
) -> f32 {
    let mut d = state.defile_h.get();
    if state.curseur_vu.get() != Some(curseur) {
        state.curseur_vu.set(Some(curseur));
        if let Some(x) = caret_x(buffer, curseur) {
            if x < d {
                d = x;
            } else if x + MARGE_H > d + largeur {
                d = x + MARGE_H - largeur;
            }
        }
    }
    let d = d.clamp(0.0, (largeur_contenu(buffer) - largeur).max(0.0));
    state.defile_h.set(d);
    d
}

/// La teinte de la selection : celle du style avec le focus, a moitie
/// transparente sans.
fn selection_sans_focus(couleur: Color, focus: bool) -> Color {
    if focus { couleur } else { Color { a: couleur.a * 0.5, ..couleur } }
}

/// Epaisseur des barres de defilement.
const EPAISSEUR: f32 = 6.0;

/// La barre horizontale (piste, pouce) en bas de la zone de texte, quand le
/// texte (`contenu` pixels de large) deborde ; le texte est decale de `dx`.
/// La piste laisse `retrait` pixels a droite (le coin de la barre verticale).
fn barre_h(zone: Rectangle, contenu: f32, dx: f32, retrait: f32) -> Option<(Rectangle, Rectangle)> {
    if contenu <= zone.width + 0.5 || zone.width < 4.0 * EPAISSEUR {
        return None;
    }
    let piste = Rectangle::new(Point::new(zone.x, zone.y + zone.height - EPAISSEUR), Size::new(zone.width - retrait, EPAISSEUR));
    let l = (piste.width * zone.width / contenu).max(2.0 * EPAISSEUR);
    let x = piste.x + (piste.width - l) * (dx / (contenu - zone.width)).clamp(0.0, 1.0);
    Some((piste, Rectangle::new(Point::new(x, piste.y), Size::new(l, EPAISSEUR))))
}

/// La barre verticale (piste, pouce) a droite de la zone de texte, quand le
/// texte (`contenu` pixels de haut) depasse ; le haut de la vue est a `dy`.
/// La piste laisse `retrait` pixels en bas (le coin de la barre horizontale).
fn barre_v(zone: Rectangle, contenu: f32, dy: f32, retrait: f32) -> Option<(Rectangle, Rectangle)> {
    if contenu <= zone.height + 0.5 || zone.height < 4.0 * EPAISSEUR {
        return None;
    }
    let piste = Rectangle::new(Point::new(zone.x + zone.width - EPAISSEUR, zone.y), Size::new(EPAISSEUR, zone.height - retrait));
    let l = (piste.height * zone.height / contenu).max(2.0 * EPAISSEUR);
    let y = piste.y + (piste.height - l) * (dy / (contenu - zone.height)).clamp(0.0, 1.0);
    Some((piste, Rectangle::new(Point::new(piste.x, y), Size::new(EPAISSEUR, l))))
}

/// Les deux barres (horizontale si `horizontal`, verticale), qui ne se
/// croisent pas dans le coin quand toutes deux sont la.
type Barre = Option<(Rectangle, Rectangle)>;
fn barres(zone: Rectangle, horizontal: bool, largeur: f32, dx: f32, hauteur: f32, dy: f32) -> (Barre, Barre) {
    let verticale = barre_v(zone, hauteur, dy, 0.0).is_some();
    let h = if horizontal { barre_h(zone, largeur, dx, if verticale { EPAISSEUR } else { 0.0 }) } else { None };
    (h, barre_v(zone, hauteur, dy, if h.is_some() { EPAISSEUR } else { 0.0 }))
}

/// Hauteur du texte et haut de la vue, en pixels. Les lignes pas encore mises
/// en page comptent pour une ligne visuelle (exact sans retour a la ligne).
fn hauteur_contenu(buffer: &iced_graphics::text::cosmic_text::Buffer) -> (f32, f32) {
    let lh = buffer.metrics().line_height;
    let scroll = buffer.scroll();
    let (mut avant, mut total) = (0.0, 0.0);
    for (i, l) in buffer.lines.iter().enumerate() {
        let h = hauteur_ligne(l, lh);
        if i < scroll.line {
            avant += h;
        }
        total += h;
    }
    (total, avant + scroll.vertical)
}

/// Hauteur d'une ligne source, repliee ou non ; pas encore mise en page : une
/// ligne visuelle (exact sans retour a la ligne).
fn hauteur_ligne(l: &iced_graphics::text::cosmic_text::BufferLine, lh: f32) -> f32 {
    match l.layout_opt().as_ref() {
        Some(lignes) if !lignes.is_empty() => lignes.iter().map(|v| v.line_height_opt.unwrap_or(lh)).sum(),
        _ => lh,
    }
}

/// Lignes a faire defiler pour que la ligne `line` se voie : 0 si elle est
/// deja entierement dans la vue ; sinon de quoi la mettre au milieu.
fn defilement_pour_voir(buffer: &iced_graphics::text::cosmic_text::Buffer, vue: f32, line: usize) -> i32 {
    let lh = buffer.metrics().line_height;
    if lh <= 0.0 || vue <= 0.0 || line >= buffer.lines.len() {
        return 0;
    }
    let haut: f32 = buffer.lines[..line].iter().map(|l| hauteur_ligne(l, lh)).sum();
    let h = hauteur_ligne(&buffer.lines[line], lh);
    let (_, dy) = hauteur_contenu(buffer);
    if haut >= dy - 0.5 && haut + h <= dy + vue + 0.5 {
        return 0;
    }
    ((haut + h * 0.5 - vue * 0.5 - dy) / lh).round() as i32
}

/// Geometrie issue des lignes visibles du moteur, y compris les lignes repliees.
fn stopped_regions(editor: &iced_graphics::text::Editor, line: usize, bounds: Rectangle) -> Vec<Rectangle> {
    editor.buffer().layout_runs().filter(|run| run.line_i == line).filter_map(|run| {
        bounds.intersection(&Rectangle {
            x: bounds.x,
            y: bounds.y + run.line_top,
            width: bounds.width,
            height: run.line_height,
        })
    }).collect()
}

#[cfg(any(test, feature = "testing"))]
impl Content {
    /// Met le texte en page sans fenetre, comme a l'affichage (tests).
    pub fn test_layout(&self, width: f32, height: f32) {
        self.0.borrow_mut().editor.update(
            Size::new(width, height), iced::Font::MONOSPACE, Pixels(13.0),
            LineHeight::default(), Wrapping::WordOrGlyph, &mut highlighter::PlainText::new(&()),
        );
    }

    /// Zones surlignees de la ligne d'arret `line`, apres `test_layout` (tests).
    pub fn test_stopped_regions(&self, line: usize) -> Vec<Rectangle> {
        let internal = self.0.borrow();
        stopped_regions(&internal.editor, line, Rectangle::new(Point::ORIGIN, internal.editor.bounds()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fond_sur_toute_la_ligne_repliee_sans_selection() {
        let mut content = Content::with_text("gpio_set_level(PIN_LED, 1); /* longue ligne de code */\nfin");
        content.test_layout(100.0, 300.0);
        let regions = content.test_stopped_regions(0);
        assert!(regions.len() > 1, "la ligne doit etre repliee");
        assert!(regions.iter().all(|r| r.x == 0.0 && r.width == 100.0));
        content.perform(Action::Move(Motion::DocumentEnd));
        content.test_layout(100.0, 300.0);
        assert!(content.selection().is_none());
        assert_eq!(content.test_stopped_regions(0), regions);
        content.test_layout(600.0, 300.0);
        assert_eq!(content.test_stopped_regions(0).len(), 1);
        assert!(content.test_stopped_regions(99).is_empty());
    }

    #[test]
    fn sans_retour_a_la_ligne_le_texte_defile_et_suit_le_curseur() {
        let mise_en_page = |c: &Content| {
            c.0.borrow_mut().editor.update(
                Size::new(100.0, 300.0), iced::Font::MONOSPACE, Pixels(13.0),
                LineHeight::default(), Wrapping::None, &mut highlighter::PlainText::new(&()),
            );
        };
        let etat = State::<highlighter::PlainText> {
            focus: None, last_click: None, drag_click: None, partial_scroll: 0.0,
            defile_h: Cell::new(0.0), curseur_vu: Cell::new(None),
            modifiers: keyboard::Modifiers::default(), barre: None, barre_v: None,
            highlighter: RefCell::new(highlighter::PlainText::new(&())),
            highlighter_settings: (), highlighter_format_address: 0,
        };
        let decalage = |c: &Content| {
            let i = c.0.borrow();
            defilement_h(&etat, i.editor.buffer(), curseur(&i.editor), 100.0)
        };
        let caret = |c: &Content| match c.0.borrow().editor.selection() {
            Cursor::Caret(p) => p.x,
            Cursor::Range(_) => panic!("pas de selection attendue"),
        };

        let mut content = Content::with_text("gpio_set_level(PIN_LED, 1); /* longue ligne de code */\nfin");
        mise_en_page(&content);
        // Une seule ligne visuelle : pas de repli.
        assert_eq!(content.0.borrow().editor.buffer().layout_runs().count(), 2);
        let contenu = largeur_contenu(content.0.borrow().editor.buffer());
        assert!(contenu > 300.0, "{contenu}");
        assert_eq!(decalage(&content), 0.0);

        // Fin de ligne : le texte defile juste assez pour voir le curseur.
        content.perform(Action::Move(Motion::End));
        mise_en_page(&content);
        let x = caret(&content);
        assert_eq!(caret_x(content.0.borrow().editor.buffer(), (0, content.cursor_position().1)), Some(x));
        let d = decalage(&content);
        assert!((d - (x + MARGE_H - 100.0)).abs() < 0.01 && d > 0.0, "{d} {x}");
        assert!((d - (contenu - 100.0)).abs() < 0.01, "au bout, rien de plus a droite");

        // La molette deplace le texte ; le curseur, immobile, ne le ramene pas.
        etat.defile_h.set(20.0);
        assert_eq!(decalage(&content), 20.0);
        // Hors bornes : ramene dans le texte.
        etat.defile_h.set(-50.0);
        assert_eq!(decalage(&content), 0.0);
        etat.defile_h.set(1e6);
        assert!((decalage(&content) - (contenu - 100.0)).abs() < 0.01);

        // Retour en debut de ligne : le curseur revient en vue a gauche.
        content.perform(Action::Move(Motion::Home));
        mise_en_page(&content);
        assert_eq!(decalage(&content), 0.0);

        // Un clic a l'ecran a x = 10 avec le decalage tombe a 10 + d dans le texte.
        etat.defile_h.set(d);
        content.perform(Action::Click(Point::new(10.0 + d, 5.0)));
        mise_en_page(&content);
        let x = caret(&content);
        assert!((x - (10.0 + d)).abs() < 8.0, "{x} {d}");

        // La barre : visible quand ca deborde, pouce a gauche puis a droite.
        let zone = Rectangle::new(Point::new(50.0, 0.0), Size::new(100.0, 300.0));
        let (piste, pouce) = barre_h(zone, contenu, 0.0, 0.0).unwrap();
        assert_eq!((piste.x, piste.width, piste.y + piste.height), (50.0, 100.0, 300.0));
        assert_eq!(pouce.x, 50.0);
        assert!(pouce.width < 100.0);
        let (_, pouce) = barre_h(zone, contenu, contenu - 100.0, 0.0).unwrap();
        assert!((pouce.x + pouce.width - 150.0).abs() < 0.01);
        assert!(barre_h(zone, 90.0, 0.0, 0.0).is_none());
    }
}

#[cfg(all(test, feature = "testing"))]
mod curseur_souris {
    use super::*;
    use iced::Element;

    #[test]
    fn la_fleche_sur_la_barre_horizontale() {
        let content = Content::with_text("gpio_set_level(PIN_LED, 1); /* une ligne bien plus longue que la zone visible */\nfin");
        let mut editeur: Element<'_, ()> = TextEditor::new(&content).on_action(|_| ()).wrapping(Wrapping::None).height(100).into();
        let renderer = crate::testing::capture::moteur();
        let (mut arbre, racine) = crate::testing::capture::disposer(&mut editeur, &renderer, 200, 100);
        let curseur = |arbre: &widget::Tree, x: f32, y: f32| {
            editeur.as_widget().mouse_interaction(arbre, Layout::new(&racine), mouse::Cursor::Available(Point::new(x, y)), &Rectangle::with_size(Size::new(200.0, 100.0)), &renderer)
        };
        // La barre : les 6 derniers pixels au-dessus du bas de la zone de texte (marge 5).
        assert_eq!(curseur(&arbre, 100.0, 30.0), mouse::Interaction::Text);
        assert_eq!(curseur(&arbre, 100.0, 92.0), mouse::Interaction::default(), "sur la piste");
        assert_eq!(curseur(&arbre, 20.0, 92.0), mouse::Interaction::default(), "sur le pouce");
        // Pendant le glisser du pouce, meme hors de la barre.
        arbre.state.downcast_mut::<State<highlighter::PlainText>>().barre = Some((20.0, 0.0));
        assert_eq!(curseur(&arbre, 100.0, 30.0), mouse::Interaction::default());
        arbre.state.downcast_mut::<State<highlighter::PlainText>>().barre = None;
        // Une ligne courte : pas de barre, le caret partout.
        let court = Content::with_text("court");
        let mut editeur: Element<'_, ()> = TextEditor::new(&court).on_action(|_| ()).wrapping(Wrapping::None).height(100).into();
        let (arbre, racine) = crate::testing::capture::disposer(&mut editeur, &renderer, 200, 100);
        let i = editeur.as_widget().mouse_interaction(&arbre, Layout::new(&racine), mouse::Cursor::Available(Point::new(100.0, 92.0)), &Rectangle::with_size(Size::new(200.0, 100.0)), &renderer);
        assert_eq!(i, mouse::Interaction::Text);
    }

    /// Sans le focus (le champ d'une recherche l'a) : `perform` selectionne
    /// loin en bas, le texte defile jusqu'a la selection et elle se dessine,
    /// attenuee.
    #[test]
    fn la_selection_se_voit_sans_le_focus() {
        let texte = (1..=40).map(|i| format!("ligne numero {i}")).collect::<Vec<_>>().join("\n");
        let mut content = Content::with_text(&texte);
        let rendre = |content: &Content| {
            let mut editeur: Element<'_, ()> = TextEditor::new(content).on_action(|_| ()).height(100).into();
            crate::testing::capture::rendre(&mut editeur, 200, 100)
        };
        let _ = rendre(&content);
        assert_eq!(content.0.borrow().editor.buffer().scroll().line, 0);

        // Ligne 35 : le curseur seul (rien de dessine sans le focus), puis la ligne selectionnee.
        content.perform(Action::Move(Motion::DocumentStart));
        for _ in 0..34 {
            content.perform(Action::Move(Motion::Down));
        }
        let sans = rendre(&content);
        let haut = content.0.borrow().editor.buffer().scroll().line;
        assert!(haut > 25, "le texte defile jusqu'au curseur : {haut}");
        content.perform(Action::Select(Motion::End));
        assert_eq!(content.selection().as_deref(), Some("ligne numero 35"));
        let avec = rendre(&content);
        let changes = sans.pixels().iter().zip(avec.pixels()).filter(|(a, b)| a != b).count();
        assert!(changes > 300, "la selection est dessinee : {changes} pixels");

        // Attenuee : la moitie de l'opacite du style.
        let c = Color::from_rgba(0.2, 0.4, 0.8, 0.9);
        assert_eq!(selection_sans_focus(c, true), c);
        assert!((selection_sans_focus(c, false).a - 0.45).abs() < 1e-6);
    }

    /// Plusieurs lignes arretees, chacune avec sa bande ; `reveal_line` fait
    /// defiler jusqu'a une ligne hors de la vue sans toucher au curseur ni a
    /// la selection, et ne bouge pas pour une ligne deja visible.
    #[test]
    fn lignes_arretees_et_reveal_line() {
        let texte = (1..=60).map(|i| format!("ligne numero {i}")).collect::<Vec<_>>().join("\n");
        let mut content = Content::with_text(&texte);
        let rendre = |content: &Content, lignes: &[usize], une: Option<usize>| {
            let mut e = TextEditor::new(content).on_action(|_| ()).height(200).wrapping(Wrapping::None);
            e = if let Some(l) = une { e.stopped_line(Some(l)) } else { e.stopped_lines(lignes.iter().copied()) };
            let mut editeur: Element<'_, ()> = e.into();
            crate::testing::capture::rendre(&mut editeur, 300, 200)
        };
        // Bande jaune fonce : (0.42, 0.34, 0.08) -> (107, 87, 20).
        let bande = |p: &tiny_skia::Pixmap| p.pixels().iter().filter(|c| {
            (c.red() as i32 - 107).abs() <= 2 && (c.green() as i32 - 87).abs() <= 2 && (c.blue() as i32 - 20).abs() <= 2
        }).count();
        let aucune = bande(&rendre(&content, &[], None));
        assert_eq!(aucune, 0);
        let une = rendre(&content, &[], Some(1));
        let n1 = bande(&une);
        assert!(n1 > 1000, "{n1}");
        assert_eq!(une.data(), rendre(&content, &[1], None).data(), "stopped_line(Some(l)) = stopped_lines([l])");
        let deux = bande(&rendre(&content, &[1, 3], None));
        assert!((deux as i32 - 2 * n1 as i32).abs() < n1 as i32 / 10, "deux bandes : {deux} contre {n1}");
        // Une ligne hors du texte ou hors de la vue : rien de plus.
        assert_eq!(bande(&rendre(&content, &[1, 99, 50], None)), n1);

        // Curseur et selection sur la ligne 3.
        content.perform(Action::Move(Motion::DocumentStart));
        content.perform(Action::Move(Motion::Down));
        content.perform(Action::Move(Motion::Down));
        content.perform(Action::Select(Motion::End));
        let pos = content.cursor_position();
        let haut = |c: &Content| c.0.borrow().editor.buffer().scroll().line;
        let _ = rendre(&content, &[], None);
        assert_eq!(haut(&content), 0);

        // Ligne 5, deja visible : rien ne bouge.
        content.reveal_line(4);
        let _ = rendre(&content, &[4], None);
        assert_eq!(haut(&content), 0);

        // Ligne 41 : au milieu de la vue, curseur et selection intacts.
        content.reveal_line(40);
        let image = rendre(&content, &[40], None);
        let h = haut(&content);
        assert!((30..=40).contains(&h), "ligne 41 vers le milieu : haut {h}");
        assert!(bande(&image) > 1000, "la ligne arretee se voit");
        assert_eq!(content.cursor_position(), pos);
        assert_eq!(content.selection().as_deref(), Some("ligne numero 3"));
        // Rendre encore ne ramene pas au curseur.
        let _ = rendre(&content, &[40], None);
        assert_eq!(haut(&content), h);
        // Deja visible : rien.
        content.reveal_line(h + 1);
        assert_eq!(haut(&content), h);
        // Vers le haut.
        content.reveal_line(0);
        let _ = rendre(&content, &[0], None);
        assert_eq!(haut(&content), 0);
        // Hors du texte : rien.
        content.reveal_line(500);
        assert_eq!(haut(&content), 0);
    }

    /// Le clic droit : le curseur sous la souris, puis le message de
    /// l'application ; dans la selection, elle reste ; sans `on_right_click`, rien.
    #[test]
    fn le_clic_droit() {
        use iced::advanced::{Shell, clipboard};
        #[derive(Debug)]
        enum Msg { Edit(Action), Droit }
        let mut content: Content = Content::with_text("premiere ligne
seconde ligne
troisieme ligne");
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(300.0, 100.0));
        let droit = Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Right));
        let passer = |content: &Content, menu: bool, p: Point| {
            let mut e = TextEditor::new(content).on_action(Msg::Edit).line_numbers(false).wrapping(Wrapping::None).height(100);
            if menu {
                e = e.on_right_click(|| Msg::Droit);
            }
            let mut editeur: Element<'_, Msg> = e.into();
            let mut arbre = widget::Tree::new(&editeur);
            let racine = editeur.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, vue.size()));
            let mut messages = vec![];
            let mut shell = Shell::new(&mut messages);
            editeur.as_widget_mut().update(&mut arbre, &droit, Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut clipboard::Null, &mut shell, &vue);
            let capture = shell.is_event_captured();
            drop(shell);
            let focus = arbre.state.downcast_ref::<State<highlighter::PlainText>>().focus.is_some();
            (messages, capture, focus)
        };
        // Sans on_right_click : rien.
        let (m, capture, focus) = passer(&content, false, Point::new(40.0, 30.0));
        assert!(m.is_empty() && !capture && !focus, "{m:?}");
        let hauteur = content.0.borrow().editor.buffer().metrics().line_height;
        let ligne = |n: f32| 5.0 + hauteur * (n + 0.5);

        // Hors de la selection : le curseur y va, puis le message ; le focus.
        let (m, capture, focus) = passer(&content, true, Point::new(40.0, ligne(1.0)));
        let [Msg::Edit(a @ Action::Click(_)), Msg::Droit] = &m[..] else { panic!("{m:?}") };
        assert!(capture && focus);
        content.perform(a.clone());
        assert_eq!(content.cursor_position().0, 1);

        // Dans la selection (la troisieme ligne) : elle reste.
        content.perform(Action::Move(Motion::DocumentEnd));
        content.perform(Action::Select(Motion::Home));
        let _ = passer(&content, true, Point::new(40.0, ligne(0.0)));
        let (m, _, _) = passer(&content, true, Point::new(40.0, ligne(2.0)));
        assert!(matches!(&m[..], [Msg::Droit]), "{m:?}");
        assert_eq!(content.selection().as_deref(), Some("troisieme ligne"));

        // Hors de l'editeur : rien.
        let (m, capture, _) = passer(&content, true, Point::new(40.0, 150.0));
        assert!(m.is_empty() && !capture, "{m:?}");
    }

    /// Met en page `content` (200 x 100, marge 5), lui passe `e` en `p` et
    /// rend les actions publiees, la fleche ou non en `p`, et les barres.
    fn passer(content: &Content, arbre: &mut Option<widget::Tree>, e: Option<Event>, p: Point) -> (Vec<Action>, bool, (Barre, Barre)) {
        use iced::advanced::{Shell, clipboard};
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(200.0, 100.0));
        let mut editeur: Element<'_, Action> = TextEditor::new(content).on_action(|a| a).height(100).into();
        let arbre = arbre.get_or_insert_with(|| widget::Tree::new(&editeur));
        arbre.diff(&editeur);
        let racine = editeur.as_widget_mut().layout(arbre, &renderer, &layout::Limits::new(Size::ZERO, vue.size()));
        let mut actions = vec![];
        if let Some(e) = e {
            let mut shell = Shell::new(&mut actions);
            editeur.as_widget_mut().update(arbre, &e, Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut clipboard::Null, &mut shell, &vue);
        }
        let fleche = editeur.as_widget().mouse_interaction(arbre, Layout::new(&racine), mouse::Cursor::Available(p), &vue, &renderer) == mouse::Interaction::default();
        let internal = content.0.borrow();
        let (hauteur, dy) = hauteur_contenu(internal.editor.buffer());
        let b = barres(Rectangle::new(Point::new(5.0, 5.0), Size::new(190.0, 90.0)), false, 0.0, 0.0, hauteur, dy);
        (actions, fleche, b)
    }

    /// La barre verticale : a droite quand le texte depasse, pouce
    /// proportionnel ; un clic dans la piste saute, le pouce se glisse, et le
    /// defilement passe par `Action::Scroll`.
    #[test]
    fn la_barre_verticale() {
        let texte = (1..=40).map(|i| format!("ligne {i}")).collect::<Vec<_>>().join("\n");
        let mut content = Content::with_text(&texte);
        let mut arbre = None;
        let clic = Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left));
        let lache = Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left));

        // En haut : le pouce en haut de la piste, la fleche dessus, le caret ailleurs.
        let (_, fleche, (_, bv)) = passer(&content, &mut arbre, None, Point::new(192.0, 50.0));
        let (piste, pouce) = bv.expect("le texte depasse");
        assert_eq!((piste.x, piste.y, piste.width, piste.height), (189.0, 5.0, 6.0, 90.0));
        assert_eq!(pouce.y, 5.0);
        assert!(pouce.height < 20.0, "40 lignes, environ 4 visibles : {pouce:?}");
        assert!(fleche);
        assert!(!passer(&content, &mut arbre, None, Point::new(100.0, 50.0)).1);

        // Un clic dans le pouce : rien ne defile ; on lache.
        let (actions, _, _) = passer(&content, &mut arbre, Some(clic.clone()), pouce.center());
        assert!(actions.is_empty(), "{actions:?}");
        assert!(passer(&content, &mut arbre, Some(lache.clone()), pouce.center()).0.is_empty());

        // Un clic en bas de la piste : le texte saute a la fin.
        let (actions, _, _) = passer(&content, &mut arbre, Some(clic.clone()), Point::new(192.0, 92.0));
        let [Action::Scroll { lines }] = actions[..] else { panic!("{actions:?}") };
        assert!(lines > 30, "{lines}");
        content.perform(Action::Scroll { lines });
        let (_, _, (_, bv)) = passer(&content, &mut arbre, None, Point::new(192.0, 92.0));
        let (_, pouce) = bv.unwrap();
        assert!((pouce.y + pouce.height - 95.0).abs() < 0.5, "pouce en bas : {pouce:?}");

        // Le glisser remonte : deux mouvements avant d'appliquer s'additionnent.
        let bouge = |y: f32| Event::Mouse(mouse::Event::CursorMoved { position: Point::new(192.0, y) });
        let a = passer(&content, &mut arbre, Some(bouge(70.0)), Point::new(192.0, 70.0)).0;
        let b = passer(&content, &mut arbre, Some(bouge(50.0)), Point::new(192.0, 50.0)).0;
        let total: i32 = a.iter().chain(&b).map(|x| match x { Action::Scroll { lines } => *lines, _ => panic!("{x:?}") }).sum();
        // Pendant le glisser, la fleche meme hors de la barre.
        assert!(passer(&content, &mut arbre, None, Point::new(100.0, 50.0)).1);
        // Lacher : fini ; le mouvement suivant ne defile plus.
        assert!(passer(&content, &mut arbre, Some(lache.clone()), Point::new(192.0, 50.0)).0.is_empty());
        assert!(passer(&content, &mut arbre, Some(bouge(10.0)), Point::new(192.0, 10.0)).0.is_empty());
        for x in a.into_iter().chain(b) {
            content.perform(x);
        }
        let (_, _, (_, bv)) = passer(&content, &mut arbre, None, Point::new(192.0, 50.0));
        let (piste, pouce) = bv.unwrap();
        // Remonte de 42 pixels sur la piste : le pouce aussi, a une ligne pres.
        let ecart = 95.0 - (pouce.y + pouce.height);
        assert!(total < 0 && (ecart - 42.0).abs() < (piste.height - pouce.height) / 30.0, "{total} {ecart}");

        // Un texte court : pas de barre.
        let court = Content::with_text("court");
        let (_, fleche, (_, bv)) = passer(&court, &mut None, None, Point::new(192.0, 50.0));
        assert!(bv.is_none() && !fleche);
    }
}

/// Un gros texte (2 192 lignes, ~150 Ko, comme la scene du robot de Bool3D) :
/// creation du `Content` et premiere mise en page, en ms. Banc, pas un test :
/// `cargo crust test --release --features testing banc_gros_texte -- --ignored --nocapture`.
#[cfg(all(test, feature = "testing"))]
mod banc_gros_texte {
    use super::*;
    use iced::Element;

    pub(super) fn gros_texte() -> String {
        (0..2192).map(|i| format!("    translate([{i}, {}, 0]) rotate([0, 90, 0]) cylinder(d = $diam_{}, h = 12.5, $fn = 48); // piece {i}\n", i * 3, i % 17)).collect()
    }

    #[test]
    #[ignore]
    fn creation_et_mise_en_page() {
        let texte = gros_texte();
        let renderer = crate::testing::capture::moteur();
        for essai in 0..2 {
            let t0 = std::time::Instant::now();
            let content = Content::with_text(&texte);
            let t1 = std::time::Instant::now();
            let mut editeur: Element<'_, ()> = TextEditor::new(&content).on_action(|_| ()).font(iced::Font::MONOSPACE).size(13).height(Length::Fill).wrapping(Wrapping::None).into();
            let _ = crate::testing::capture::disposer(&mut editeur, &renderer, 700, 900);
            let t2 = std::time::Instant::now();
            eprintln!("essai {essai} : {} octets, with_text {:.0} ms, premiere mise en page {:.0} ms", texte.len(), (t1 - t0).as_secs_f64() * 1e3, (t2 - t1).as_secs_f64() * 1e3);
        }
    }

    /// Le texte colle donne les memes lignes (fins de ligne comprises) que
    /// `Editor::with_text` d'iced, le curseur au debut.
    #[test]
    fn memes_lignes_que_with_text() {
        for texte in ["", "a", "a\n", "a\nb", "\n\nx\n\n", "un\r\ndeux\r\n", "mixte\r\nlf\ncr\rfin", "é😀 accents\n\ttab", &gros_texte()] {
            let content: Content = Content::with_text(texte);
            let iced_seul = <iced::Renderer as text::Renderer>::Editor::with_text(texte);
            let voulu: Vec<(String, text::editor::LineEnding)> = (0..iced_seul.line_count()).map(|i| { let l = iced_seul.line(i).unwrap(); (l.text.to_string(), l.ending) }).collect();
            let interne = content.0.borrow();
            let obtenu: Vec<(String, text::editor::LineEnding)> = (0..interne.editor.line_count()).map(|i| { let l = interne.editor.line(i).unwrap(); (l.text.to_string(), l.ending) }).collect();
            assert_eq!(obtenu, voulu, "{texte:?}");
            drop(interne);
            assert_eq!(content.cursor_position(), (0, 0), "{texte:?}");
        }
    }
}
