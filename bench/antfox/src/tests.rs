use super::*;

fn colony(mode: u32, workers: u32) -> Box<Colony> {
    // The test owns the handle and drops it after the last borrowed decision.
    unsafe { Box::from_raw(ant_new(16, workers, mode, true)) }
}

fn probe(worker: u32, restart: bool) -> Decision {
    Decision {
        worker,
        original: 0,
        alternative: 1,
        best: 4,
        restart,
    }
}

#[test]
fn reinforcement_and_repulsion() {
    let mut t = Trails::new(16, 2);
    t.record(&[1, 2, 3, 4], 4, 2);
    t.record(&[2, 3, 4], 4, 2);
    t.record(&[0, 4], 4, 2);
    assert_eq!(t.vertices[4].quality, 5);
    assert_eq!(t.vertices[4].failures, 1);
    assert_eq!(t.choose(&probe(0, false), &[], 3), 1);
    assert_eq!(t.vertices[0].score(1), -1);
    assert_eq!(t.vertices[4].score(2), 5);
    assert_eq!(t.vertices[4].score(3), 4);
    let mut t = Trails::new(16, 1);
    t.record(&[0], 4, 1);
    assert_eq!(t.vertices[0].failures, 0);
}

#[test]
fn choice_precedes_deposit_and_restart_is_gated() {
    for mode in 1..=3 {
        let c = colony(mode, 1);
        assert_eq!(c.decide(&probe(0, true), &[1, 2, 3, 4]), 0);
        assert_eq!(c.decide(&probe(0, true), &[]), u32::from(mode == 3));
        assert_eq!(c.decide(&probe(0, false), &[]), 1);
    }
}

#[test]
fn sharing_and_specialization() {
    for mode in 3..=5 {
        let c = colony(mode, 4);
        c.decide(&probe(1, true), &[1, 2, 3, 4]);
        assert_eq!(c.decide(&probe(2, true), &[]), u32::from(mode >= 4));
        if mode == 5 {
            assert_eq!(c.decide(&probe(0, true), &[]), 0);
            assert_eq!(c.decide(&probe(1, true), &[]), 0);
            c.decide(&probe(2, true), &[0]);
            assert_eq!(c.decide(&probe(1, true), &[]), 1);
        }
    }
}

#[test]
fn pair_identity_eviction_and_choice() {
    let mut t = Trails::new(16, 6);
    t.record(&[1, 2], 2, 6);
    assert_eq!(t.affinity(1, &[2]), 4);
    assert_eq!(t.affinity(2, &[1]), 4);
    t.vertices[0].quality = 5;
    assert_eq!(t.choose(&probe(0, false), &[2], 3), 1);
    assert_eq!(t.pair_changes, 1);
    assert_eq!(t.choose(&probe(0, true), &[2], 3), 0);
    let i = slot(pair_key(1, 2), t.pairs.len());
    t.pairs[i].key = pair_key(3, 4);
    assert_eq!(t.affinity(1, &[2]), 0);
}

#[test]
fn stagnation_accelerates_decay_until_progress() {
    for mode in [6, 7] {
        let mut t = Trails::new(16, mode);
        t.record(&[1, 2], 2, mode);
        for _ in 1..288 {
            t.record(&[], 2, mode);
        }
        assert_eq!(t.evaporations, if mode == 7 { 3 } else { 2 });
        assert_eq!(t.affinity(2, &[1]), if mode == 7 { 0 } else { 1 });
        let before = t.evaporations;
        for _ in 0..32 {
            t.record(&[], 3, mode);
        }
        assert_eq!(t.evaporations, before);
    }
}

#[test]
fn all_workers_finish_before_free() {
    let c = colony(7, 4);
    std::thread::scope(|s| {
        for worker in 0..4 {
            let c = &c;
            s.spawn(move || {
                for _ in 0..1024 {
                    assert!(c.decide(&probe(worker, false), &[1, 2, 3, 4]) <= 1);
                }
            });
        }
    });
    assert_eq!(c.tables[0].lock().unwrap().samples, 4096);
    unsafe {
        ant_free(Box::into_raw(c), false);
    }
}

#[test]
fn independent_workers_cannot_read_each_others_trails() {
    let c = unsafe { Box::from_raw(ant_new(16, 4, 7, false)) };
    c.decide(&probe(0, true), &[1, 2, 3, 4]);
    assert_eq!(c.decide(&probe(2, true), &[]), 0);
}
