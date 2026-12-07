// SPDX-License-Identifier: GPL-3.0-or-later
use hodoku_engine::phase5::{als, catalogue, scoring::Policy, Step};

fn marked_steps(kind: &str, evidence: &str) -> Vec<Step> {
    let mut values = [0; 81];
    let mut masks = [0; 81];
    let mut fixed = [false; 81];
    for (cell, token) in include_str!("../../board/verification/als-xz-position.txt")
        .lines()
        .filter(|line| !line.starts_with('#'))
        .flat_map(str::split_whitespace)
        .enumerate()
    {
        if let Some(value) = token.strip_prefix('g').or_else(|| token.strip_prefix('+')) {
            values[cell] = value.parse().unwrap();
            fixed[cell] = token.starts_with('g');
        } else {
            masks[cell] = token
                .bytes()
                .fold(0, |mask, digit| mask | (1 << (digit - b'1')));
        }
    }
    let policy = Policy::read(
        &format!("{kind},4,0,0\n%markedAls={evidence}"),
        [0, 800, 1000, 1600, 1800, i32::MAX],
        5,
        false,
    )
    .unwrap();
    catalogue::collect(&values, &masks, &fixed, &policy, &|| false)
        .unwrap()
        .steps
}

#[test]
fn marked_als_xz_returns_the_proven_rccs_and_exact_deletions() {
    let steps = marked_steps("ALS_XZ", "authored;66:9;13,22,31,58,67:9");
    let [step] = steps.as_slice() else {
        panic!("expected one ALS-XZ proof")
    };
    assert_eq!(step.kind, "ALS_XZ");
    assert_eq!(step.restricted, [(0, 1, 1, 4, 3)]);
    assert_eq!(step.alses[0].0, [66]);
    assert_eq!(step.alses[1].0, [13, 22, 31, 58, 67]);
    let mut deletes = step.deletes.clone();
    deletes.sort_unstable();
    assert_eq!(deletes, [(4, 6), (4, 9), (24, 6), (49, 9)]);
}

#[test]
fn named_als_can_complete_one_mark_but_cannot_discard_other_marks() {
    let one_side = marked_steps("ALS_XZ", "named;66:1");
    let [step] = one_side.as_slice() else {
        panic!("expected a named ALS-XZ proof")
    };
    assert_eq!(step.alses.len(), 2);
    assert!(step.restricted.iter().any(|&(a, b, first, second, usage)| {
        (step.alses[a].0 == [66] || step.alses[b].0 == [66])
            && ((first == 1 && usage & 1 != 0) || (second == 1 && usage & 2 != 0))
    }));
    for kind in ["ALS_XZ", "ALS_XY_WING", "ALS_XY_CHAIN"] {
        assert!(marked_steps(kind, "named;66:9;13,22,31,58,67:9;13,22:4;58:4").is_empty());
    }
    assert!(marked_steps("ALS_XZ", "authored;13,22:4;16:4").is_empty());
}

#[test]
fn pure_wing_and_long_chain_can_use_all_selected_als_groups() {
    let wing = marked_steps("ALS_XY_WING", "authored;13,22,31:64;13,22,58:1;66,67:65");
    let [wing] = wing.as_slice() else {
        panic!("expected one ALS-XY-Wing proof")
    };
    let mut deletes = wing.deletes.clone();
    deletes.sort_unstable();
    assert_eq!(deletes, [(4, 6), (4, 9), (24, 6), (49, 9)]);
    assert_eq!(wing.restricted.len(), 2);

    let chain = marked_steps(
        "ALS_XY_CHAIN",
        "authored;13,22:4;58:5;37,55,73:257;46,55,73:257;13,22,58:1",
    );
    let [chain] = chain.as_slice() else {
        panic!("expected one complete ALS chain")
    };
    assert_eq!(chain.alses.len(), 5);
    assert_eq!(chain.restricted.len(), 4);
    assert_eq!(
        chain.deletes,
        [(4, 6), (24, 6), (3, 9), (4, 9), (16, 9), (31, 9), (49, 9)]
    );
}

#[test]
fn death_blossom_petals_do_not_form_an_ordered_chain() {
    // Frozen Java regression library line 1464 (verification/als/library-samples.txt).
    #[rustfmt::skip]
    let masks = [
          0,   0,  0,   0,   6, 258, 0, 272,  20,
          0,   0,  0,  33, 292, 257, 0, 384, 132,
          0,   0,  0,   0,   0,   0, 0,   0,   0,
          9,   0,  0, 272,   0,  24, 0,  33, 288,
         73, 272, 24,   0, 392,   0, 0, 129, 192,
         96, 288,  0,   0,   0, 384, 0,   0, 448,
         42,   0, 24,   0, 130, 146, 0,   0,  48,
          0,  48,  0,  33,  40,  25, 0,   0,   0,
         34,   0,  0, 272, 290,   0, 0,  48,   0,
    ];
    let steps = als::catalogue(&masks, "DEATH_BLOSSOM", false, false, true, 6, &|| false);
    assert_eq!(steps.len(), 3);
    for (step, first_petal) in steps.iter().zip([&[14][..], &[5, 14], &[4, 5, 14]]) {
        assert_eq!(step.indices, [68]);
        assert_eq!(step.deletes, [(50, 9)]);
        assert_eq!(step.alses[0].0, first_petal);
        assert_eq!(step.restricted.len(), 3);
        assert!(step.chains.is_empty());
    }
}
