// SPDX-License-Identifier: GPL-3.0-or-later
use super::*;
use crate::InvalidInput;

#[derive(Clone, Copy)]
struct MarkedGroup {
    cells: u128,
    digits: u16,
}

pub(in crate::phase5) struct Selection {
    groups: Vec<MarkedGroup>,
    authored: bool,
}

impl Selection {
    pub(in crate::phase5) fn read(input: &str) -> Result<Self, InvalidInput> {
        let (mode, input) = input.split_once(';').ok_or(InvalidInput)?;
        let authored = match mode {
            "authored" => true,
            "named" => false,
            _ => return Err(InvalidInput),
        };
        let mut groups: Vec<MarkedGroup> = Vec::new();
        for (index, row) in input.split(';').enumerate() {
            if index >= 6 {
                return Err(InvalidInput);
            }
            let (members, marks) = row.split_once(':').ok_or(InvalidInput)?;
            let marks = marks.parse::<u16>().map_err(|_| InvalidInput)?;
            if !(1..=511).contains(&marks) {
                return Err(InvalidInput);
            }
            let mut cells = 0u128;
            for cell in members.split(',') {
                let cell = cell.parse::<usize>().map_err(|_| InvalidInput)?;
                if cell >= 81 || (1 << cell) & cells != 0 {
                    return Err(InvalidInput);
                }
                cells |= 1 << cell;
            }
            if !(1..=8).contains(&cells.count_ones()) {
                return Err(InvalidInput);
            }
            if let Some(same) = groups.iter_mut().find(|group| group.cells == cells) {
                same.digits |= marks;
            } else {
                groups.push(MarkedGroup {
                    cells,
                    digits: marks,
                });
            }
        }
        Ok(Self { groups, authored })
    }

    fn boxed_als(&self, masks: &[u16; 81], positions: &[u128; 10]) -> Option<Vec<Als>> {
        self.groups
            .iter()
            .map(|group| {
                let mut union = 0;
                for c in cells(group.cells) {
                    let candidates = masks[usize::from(c)];
                    if candidates == 0 {
                        return None;
                    }
                    union |= candidates;
                }
                if union.count_ones() != group.cells.count_ones() + 1
                    || union & group.digits != group.digits
                    || !UNITS.iter().any(|unit| unit & group.cells == group.cells)
                {
                    return None;
                }
                Some(Als::new(group.cells, union, positions))
            })
            .collect()
    }

    fn covered(&self, step: &Step) -> bool {
        self.groups.iter().all(|mark| {
            let Some(index) = step.alses.iter().position(|(members, _)| {
                members.iter().fold(0u128, |set, &c| set | (1 << c)) == mark.cells
            }) else {
                return false;
            };
            let mut used = 0;
            for (offset, &(a, b, first, second, active)) in step.restricted.iter().enumerate() {
                let (a, b) = if step.kind == "ALS_XY_CHAIN" {
                    (offset, offset + 1)
                } else {
                    (a, b)
                };
                if index == a || index == b {
                    if active & 1 != 0 && first != 0 {
                        used |= 1 << (first - 1);
                    }
                    if active & 2 != 0 && second != 0 {
                        used |= 1 << (second - 1);
                    }
                }
            }
            used & mark.digits == mark.digits
        })
    }

    pub(in crate::phase5) fn search(
        &self,
        masks: &[u16; 81],
        kind: &str,
        overlap: bool,
        forward_only: bool,
        chain_length: usize,
        cancelled: &dyn Fn() -> bool,
    ) -> Vec<Step> {
        if cancelled() {
            return Vec::new();
        }
        let positions = digit_sets(masks);
        let Some(boxed) = self.boxed_als(masks, &positions) else {
            return Vec::new();
        };
        let marked: Vec<_> = self.groups.iter().map(|group| group.digits).collect();
        let boxed_links = restricted_links(&boxed, true, Some(&marked), cancelled);
        if disconnected(&boxed_links) {
            return Vec::new();
        }
        let (groups, mut edges) = if self.authored {
            (boxed, boxed_links)
        } else {
            let groups = all(masks, &positions, cancelled);
            let edges = links(&groups, overlap, cancelled);
            (groups, edges)
        };
        let mut best: Option<Step> = None;
        let mut consider = |step: Step| {
            if self.covered(&step)
                && best
                    .as_ref()
                    .is_none_or(|existing| compare(&step, existing).is_lt())
            {
                best = Some(step);
            }
            None
        };
        match kind {
            "ALS_XZ" => {
                xz(&groups, &edges, true, &mut consider);
            }
            "ALS_XY_WING" => {
                xy_wing(
                    &groups,
                    &edges,
                    self.authored || overlap,
                    true,
                    &mut consider,
                    cancelled,
                );
            }
            "ALS_XY_CHAIN" => {
                if self.authored || !forward_only {
                    let half = edges.len();
                    edges.extend_from_within(..);
                    for link in &mut edges[half..] {
                        std::mem::swap(&mut link.a, &mut link.b);
                    }
                }
                let limit = if self.authored {
                    groups.len().saturating_sub(1)
                } else {
                    chain_length
                };
                best = chain::search(
                    &groups,
                    &edges,
                    false,
                    true,
                    limit,
                    Some(&|step| self.covered(step)),
                    cancelled,
                )
                .into_iter()
                .min_by(compare);
                if let Some(step) = &mut best {
                    for (index, link) in step.restricted.iter_mut().enumerate() {
                        (link.0, link.1) = (index, index + 1);
                    }
                }
            }
            _ => {}
        }
        if cancelled() {
            Vec::new()
        } else {
            best.into_iter().collect()
        }
    }
}

fn disconnected(edges: &[Link]) -> bool {
    let Some(first) = edges.first() else {
        return false;
    };
    let mut reachable = HashSet::from([first.a]);
    let mut queue = vec![first.a];
    while let Some(group) = queue.pop() {
        for edge in edges {
            let target = if group == edge.a {
                edge.b
            } else if group == edge.b {
                edge.a
            } else {
                continue;
            };
            if reachable.insert(target) {
                queue.push(target);
            }
        }
    }
    edges.iter().any(|edge| !reachable.contains(&edge.a))
}
