///|
/// In-memory event storage for the Nostr relay
pub struct EventStore {
  events : Array[@event.Event]
  max_events : Int
}

///|
pub(all) enum AddOutcome {
  Added // stored (possibly replacing an older replaceable event)
  Duplicate // already have this exact event id
  Stale // a newer replaceable/addressable event exists for this key
  Failed(String) // storage backend error
}

///|
pub(all) enum DeleteOutcome {
  Deleted // the referenced event was removed
  NotFound // no stored event with this id
  NotAuthor // the event exists but belongs to another pubkey
  DeleteFailed(String) // storage backend error
}

///|
pub fn new_store(max_events : Int) -> EventStore {
  { events: [], max_events }
}

///|
fn find_index(store : EventStore, pred : (@event.Event) -> Bool) -> Int {
  for i, ev in store.events {
    if pred(ev) {
      return i
    }
  }
  -1
}

///|
/// Add an event to the store, honouring NIP-01 storage semantics for
/// replaceable and addressable kinds. Ephemeral events must not be passed
/// here (the relay layer broadcasts them without storing).
pub fn EventStore::add(self : EventStore, ev : @event.Event) -> AddOutcome {
  if find_index(self, fn(e) { e.id == ev.id }) >= 0 {
    return Duplicate
  }
  let replace_idx = if @event.is_replaceable_kind(ev.kind) {
    find_index(self, fn(e) { e.pubkey == ev.pubkey && e.kind == ev.kind })
  } else if @event.is_addressable_kind(ev.kind) {
    let d = ev.d_tag()
    find_index(self, fn(e) {
      e.pubkey == ev.pubkey && e.kind == ev.kind && e.d_tag() == d
    })
  } else {
    -1
  }
  if replace_idx >= 0 {
    let existing = self.events[replace_idx]
    // On equal timestamps NIP-01 keeps the event with the lowest id
    if existing.created_at > ev.created_at ||
      (existing.created_at == ev.created_at && existing.id < ev.id) {
      return Stale
    }
    let _ = self.events.remove(replace_idx)
  }
  if self.events.length() >= self.max_events {
    let _ = self.events.remove(0)
  }
  self.events.push(ev)
  Added
}

///|
/// NIP-59: a kind-1059 gift wrap is only visible to the pubkeys it is
/// p-tagged for; `viewers` are the pubkeys the client authenticated as.
pub fn gift_wrap_visible(ev : @event.Event, viewers : Array[String]) -> Bool {
  if ev.kind != 1059 && ev.kind != 21059 {
    return true
  }
  ev.tags.any(fn(tag) {
    tag.length() >= 2 && tag[0] == "p" && viewers.contains(tag[1])
  })
}

///|
/// Return events matching the filter, newest first, honouring the
/// filter's limit when present. Gift wraps not addressed to one of
/// `viewers` are skipped before the limit is applied.
pub fn EventStore::query(
  self : EventStore,
  f : @filter.Filter,
  viewers? : Array[String] = [],
) -> Array[@event.Event] {
  let result : Array[@event.Event] = []
  for ev in self.events {
    if f.matches(ev) && gift_wrap_visible(ev, viewers) {
      result.push(ev)
    }
  }
  result.sort_by(fn(a, b) {
    if a.created_at > b.created_at {
      -1
    } else if a.created_at < b.created_at {
      1
    } else if a.id < b.id {
      -1
    } else if a.id > b.id {
      1
    } else {
      0
    }
  })
  match f.limit {
    Some(limit) => {
      let n = if limit < 0 { 0 } else { limit }
      if result.length() > n {
        result.truncate(n)
      }
    }
    None => ()
  }
  result
}

///|
/// Count the union of all filters without applying their per-REQ limits.
pub fn EventStore::count_filtered(
  self : EventStore,
  filters : Array[@filter.Filter],
  now : UInt64,
  viewers? : Array[String] = [],
) -> Int {
  let seen : Map[String, Bool] = {}
  for ev in self.events {
    if ev.is_expired(now) || !gift_wrap_visible(ev, viewers) {
      continue
    }
    for f in filters {
      if f.matches(ev) {
        seen.set(ev.id, true)
        break
      }
    }
  }
  seen.length()
}

///|
/// NIP-09: remove the event with this id, but only when it is authored by
/// `pubkey`, so a deletion request can never remove another user's events.
pub fn EventStore::delete(
  self : EventStore,
  id : String,
  pubkey : String,
) -> DeleteOutcome {
  let idx = find_index(self, fn(e) { e.id == id })
  if idx < 0 {
    return NotFound
  }
  if self.events[idx].pubkey != pubkey {
    return NotAuthor
  }
  let _ = self.events.remove(idx)
  Deleted
}

///|
/// NIP-59 permits a gift-wrap recipient to delete a referenced kind-1059 event.
/// A gift wrap addressed to somebody else reports NotFound, so a deletion
/// request cannot be used to probe for hidden gift wraps.
pub fn EventStore::delete_gift_wrap(
  self : EventStore,
  id : String,
  recipient : String,
) -> DeleteOutcome {
  let idx = find_index(self, fn(e) { e.id == id })
  if idx < 0 {
    return NotFound
  }
  let ev = self.events[idx]
  if ev.kind != 1059 {
    return NotAuthor
  }
  if !ev.tags.any(fn(tag) {
      tag.length() >= 2 && tag[0] == "p" && tag[1] == recipient
    }) {
    return NotFound
  }
  let _ = self.events.remove(idx)
  Deleted
}

///|
pub fn EventStore::count(self : EventStore) -> Int {
  self.events.length()
}
