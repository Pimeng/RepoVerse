//! Prints reproducible worker timings without opening a graphical window.
//! Run with REPOSITORY, dedicated INDEX_DIRECTORY and optional SEARCH_HASH arguments.
use std::{
    env,
    path::PathBuf,
    thread,
    time::{Duration, Instant},
};

use repoverse_application::{Payload, Request, TaskHub, TaskId};
use serde_json::{Value, json};

fn wait(hub: &mut TaskHub, id: TaskId) -> repoverse_core::Result<Payload> {
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            return event.result;
        }
        thread::sleep(Duration::from_millis(2));
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = env::args_os().skip(1);
    let repo = PathBuf::from(args.next().ok_or("expected a local repository")?);
    let root = PathBuf::from(args.next().ok_or("expected a dedicated index folder")?);
    let hash = args.next().map(|s| s.to_string_lossy().into_owned());
    let mut hub = TaskHub::with_index_directory(Some(root))?;
    for (i, limit) in [100_000, 200_000, 400_000, 800_000, 1_000_000]
        .into_iter()
        .enumerate()
    {
        let start = Instant::now();
        let id = hub.submit(if i == 0 {
            Request::Open(repo.clone(), limit)
        } else {
            Request::More(limit)
        });
        let Payload::Snapshot(s) = wait(&mut hub, id)? else {
            unreachable!()
        };
        let t = &s.timings;
        let x = &s.index_status;
        println!(
            "{}",
            json!({"metric":"snapshot","rows":s.layout.ids().len(),"covered":s.covered(),"complete":s.complete(),
            "wall_ms":ms(start.elapsed()),"open_ms":ms(t.open),"walk_ms":ms(t.order),"history_ms":ms(t.history),
            "topology_ms":ms(t.topology),"layout_ms":ms(t.layout),"hits":x.hits,"misses":x.misses,"status":x.status,
            "index_bytes":x.bytes,"lookup_ms":ms(x.lookup_time),"git_ms":ms(x.git_time),"insert_ms":ms(x.write_time),"git_batches":x.batches})
        );
        if !s.has_more {
            break;
        }
    }
    for term in hash
        .into_iter()
        .chain(["history-profile-no-match-4535dd51".into()])
    {
        let start = Instant::now();
        let id = hub.submit(Request::History {
            text: term.clone(),
            tip: None,
            offset: 0,
        });
        let Payload::History { entries, has_more } = wait(&mut hub, id)? else {
            unreachable!()
        };
        println!(
            "{}",
            json!({"metric":"search","term":term,"ms":ms(start.elapsed()),"rows":entries.iter().map(|h|h.row).collect::<Vec<_>>(),"more":has_more})
        );
    }
    let id = hub.submit(Request::History {
        text: "history-profile-no-match-78096c76".into(),
        tip: None,
        offset: 0,
    });
    thread::sleep(Duration::from_millis(50));
    let start = Instant::now();
    hub.cancel(id);
    let canceled = matches!(wait(&mut hub, id), Err(repoverse_core::Error::Canceled));
    println!(
        "{}",
        json!({"metric":"cancel","ms":ms(start.elapsed()),"canceled":canceled})
    );
    Ok(())
}

fn ms(d: Duration) -> Value {
    json!((d.as_secs_f64() * 1_000_000.0).round() / 1000.0)
}
