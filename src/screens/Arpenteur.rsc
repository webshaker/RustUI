//! `Arpenteur` : l'operation qui releve le rectangle a l'ecran de chaque
//! `Repere`, en tenant compte du defilement des zones qui defilent.

use std::collections::HashMap;

use iced::advanced::widget::operation::Scrollable;
use iced::advanced::widget::{Id, Operation};
use iced::{Rectangle, Vector};

import { CleRepere } from "./Repere.rsc";

#[derive(Default)]
pub(crate) class Arpenteur {
    /// Le rectangle de chaque repere, en pixels de la fenetre.
    pub(crate) rects: HashMap<String, Rectangle>,
    /// Le decalage des zones qui defilent englobantes, cumule.
    decalages: Vec<Vector>,
    /// Le defilement de la zone qui vient de se signaler, pour ses enfants.
    a_venir: Vector,

    fn decalage(&self) -> Vector {
        self.decalages.last().copied().unwrap_or(Vector::ZERO)
    }

    impl Operation {
        fn traverse(&mut self, operate: &mut dyn FnMut(&mut dyn Operation)) {
            let d = self.decalage() + std::mem::replace(&mut self.a_venir, Vector::ZERO);
            self.decalages.push(d);
            operate(self);
            self.decalages.pop();
        }

        fn scrollable(&mut self, _id: Option<&Id>, _bounds: Rectangle, _content_bounds: Rectangle, translation: Vector, _state: &mut dyn Scrollable) {
            self.a_venir = translation;
        }

        fn custom(&mut self, _id: Option<&Id>, bounds: Rectangle, state: &mut dyn std::any::Any) {
            if let Some(CleRepere(cle)) = state.downcast_ref::<CleRepere>() {
                let d = self.decalage();
                self.rects.insert(cle.clone(), Rectangle { x: bounds.x - d.x, y: bounds.y - d.y, ..bounds });
            }
        }
    }
}
