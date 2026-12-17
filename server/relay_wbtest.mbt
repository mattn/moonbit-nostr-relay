///|
fn test_config() -> Config {
  // Fixed clock: old enough that the NIP-22 past limit is inactive and the
  // small created_at values used throughout these tests stay acceptable
  {
    host: "127.0.0.1",
    port: 0,
    max_events: 100,
    verify_sigs: false,
    min_pow_difficulty: 0,
    now: fn() { 100000 },
  }
}

///|
fn dump(out : Array[Outgoing]) -> Array[String] {
  out.map(fn(o) { o.client_id + " <- " + o.message })
}

///|
fn head(s : String, n : Int) -> String {
  if s.length() <= n {
    s
  } else {
    s[0:n].to_owned()
  }
}

///|
fn fake_event_json(
  id : String,
  pubkey : String,
  created_at : UInt64,
  kind : UInt,
  tags_json : String,
  content : String,
) -> String {
  "[\"EVENT\",{\"id\":\"\{id}\",\"pubkey\":\"\{pubkey}\",\"created_at\":\{created_at},\"kind\":\{kind},\"tags\":\{tags_json},\"content\":\"\{content}\",\"sig\":\"\{fake_sig}\"}]"
}

///|
let fake_id1 : String = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

///|
let fake_id2 : String = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

///|
let fake_pk : String = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

///|
let fake_sig : String = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"

///|
test "req then event broadcast" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  // Subscribe client 1 to kind-1 notes
  let r1 = relay.handle_message("1", "[\"REQ\",\"sub1\",{\"kinds\":[1]}]")
  inspect(
    dump(r1),
    content=(
      #|[1 <- ["EOSE","sub1"]]
    ),
  )
  // Client 2 publishes a kind-1 note: OK to sender, EVENT to subscriber
  let r2 = relay.handle_message(
    "2",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[]", "hello"),
  )
  inspect(
    dump(r2),
    content=(
      #|[2 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",true,""], 1 <- ["EVENT","sub1",{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","pubkey":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","created_at":1000,"kind":1,"tags":[],"content":"hello","sig":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"}]]
    ),
  )
  // A kind-7 event does not match the subscription: OK only
  let r3 = relay.handle_message(
    "2",
    fake_event_json(fake_id2, fake_pk, 1001, 7, "[]", "+"),
  )
  inspect(
    dump(r3),
    content=(
      #|[2 <- ["OK","cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",true,""]]
    ),
  )
  // Duplicate publish
  let r4 = relay.handle_message(
    "2",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[]", "hello"),
  )
  inspect(
    dump(r4),
    content=(
      #|[2 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",true,"duplicate: already have this event"]]
    ),
  )
  // A new subscriber gets stored history (newest first) then EOSE
  let r5 = relay.handle_message(
    "3",
    "[\"REQ\",\"s\",{\"authors\":[\"\{fake_pk}\"]}]",
  )
  inspect(
    dump(r5).map(fn(s) { head(s, 30) }),
    content=(
      #|[3 <- ["EVENT","s",{"id":"ccccc, 3 <- ["EVENT","s",{"id":"aaaaa, 3 <- ["EOSE","s"]]
    ),
  )
  // CLOSE then publish: subscriber 1 closed sub1, no more broadcast
  let _ = relay.handle_message("1", "[\"CLOSE\",\"sub1\"]")
  let r6 = relay.handle_message(
    "2",
    fake_event_json(
      "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee", fake_pk,
      1002, 1, "[]", "again",
    ),
  )
  inspect(
    dump(r6),
    content=(
      #|[2 <- ["OK","eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",true,""], 3 <- ["EVENT","s",{"id":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","pubkey":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","created_at":1002,"kind":1,"tags":[],"content":"again","sig":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"}]]
    ),
  )
  inspect(
    relay.stats(),
    content=(
      #|events: 3, clients: 2, subscriptions: 1
    ),
  )
}

///|
test "NIP-45 COUNT unions filters, deduplicates, and ignores REQ limits" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  let _ = relay.handle_message(
    "1",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[]", "one"),
  )
  let _ = relay.handle_message(
    "1",
    fake_event_json(fake_id2, fake_pk, 1001, 7, "[]", "two"),
  )
  inspect(
    dump(
      relay.handle_message(
        "2",
        "[\"COUNT\",\"c\",{\"authors\":[\"\{fake_pk}\"],\"limit\":1},{\"kinds\":[1]}]",
      ),
    ),
    content=(
      #|[2 <- ["COUNT","c",{"count":2}]]
    ),
  )
  inspect(
    relay.stats(),
    content=(
      #|events: 2, clients: 0, subscriptions: 0
    ),
  )
}

///|
test "filters: since until limit tags" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  for i = 0; i < 5; i = i + 1 {
    let id = "\{i}000000000000000000000000000000000000000000000000000000000000000"
    let tags = if i % 2 == 0 {
      "[[\"t\",\"even\"]]"
    } else {
      "[[\"t\",\"odd\"]]"
    }
    let _ = relay.handle_message(
      "1",
      fake_event_json(id, fake_pk, (1000 + i).to_uint64(), 1, tags, "n\{i}"),
    )
  }
  // since/until window
  let r1 = relay.handle_message(
    "2", "[\"REQ\",\"w\",{\"since\":1001,\"until\":1003}]",
  )
  inspect(
    dump(r1).map(fn(s) { head(s, 28) }),
    content=(
      #|[2 <- ["EVENT","w",{"id":"300, 2 <- ["EVENT","w",{"id":"200, 2 <- ["EVENT","w",{"id":"100, 2 <- ["EOSE","w"]]
    ),
  )
  // limit: newest two only
  let r2 = relay.handle_message("2", "[\"REQ\",\"l\",{\"limit\":2}]")
  inspect(
    dump(r2).map(fn(s) { head(s, 28) }),
    content=(
      #|[2 <- ["EVENT","l",{"id":"400, 2 <- ["EVENT","l",{"id":"300, 2 <- ["EOSE","l"]]
    ),
  )
  // tag filter
  let r3 = relay.handle_message("2", "[\"REQ\",\"t\",{\"#t\":[\"odd\"]}]")
  inspect(
    dump(r3).map(fn(s) { head(s, 28) }),
    content=(
      #|[2 <- ["EVENT","t",{"id":"300, 2 <- ["EVENT","t",{"id":"100, 2 <- ["EOSE","t"]]
    ),
  )
}

///|
test "replaceable and ephemeral kinds" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  // kind 0 metadata: newer replaces older
  let _ = relay.handle_message(
    "1",
    fake_event_json(fake_id1, fake_pk, 1000, 0, "[]", "old profile"),
  )
  let _ = relay.handle_message(
    "1",
    fake_event_json(fake_id2, fake_pk, 2000, 0, "[]", "new profile"),
  )
  let r1 = relay.handle_message("2", "[\"REQ\",\"m\",{\"kinds\":[0]}]")
  inspect(
    dump(r1).map(fn(s) { head(s, 28) }),
    content=(
      #|[2 <- ["EVENT","m",{"id":"ccc, 2 <- ["EOSE","m"]]
    ),
  )
  // Publishing an older replaceable event is rejected as stale
  let r2 = relay.handle_message(
    "1",
    fake_event_json(
      "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", fake_pk,
      500, 0, "[]", "stale profile",
    ),
  )
  inspect(
    dump(r2),
    content=(
      #|[1 <- ["OK","ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",false,"replaced: have a newer event for this key"]]
    ),
  )
  // Ephemeral kind: broadcast but not stored
  let _ = relay.handle_message("2", "[\"REQ\",\"e\",{\"kinds\":[20001]}]")
  let r3 = relay.handle_message(
    "1",
    fake_event_json(
      "1111111111111111111111111111111111111111111111111111111111111111", fake_pk,
      3000, 20001, "[]", "gone",
    ),
  )
  inspect(
    dump(r3).map(fn(s) { head(s, 20) }),
    content=(
      #|[1 <- ["OK","11111111, 2 <- ["EVENT","e",{"]
    ),
  )
  inspect(
    relay.stats(),
    content=(
      #|events: 1, clients: 1, subscriptions: 2
    ),
  )
}

///|
test "NIP-09 event deletion" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  let other_pk = "9999999999999999999999999999999999999999999999999999999999999999"
  let other_id = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  let unknown_id = "4444444444444444444444444444444444444444444444444444444444444444"
  // One note from our user, one from somebody else
  let _ = relay.handle_message(
    "1",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[]", "mine"),
  )
  let _ = relay.handle_message(
    "1",
    fake_event_json(other_id, other_pk, 1001, 1, "[]", "theirs"),
  )
  // A kind-5 referencing another user's event is rejected
  let r1 = relay.handle_message(
    "1",
    fake_event_json(
      "2222222222222222222222222222222222222222222222222222222222222222",
      fake_pk,
      1100,
      5,
      "[[\"e\",\"\{other_id}\"]]",
      "",
    ),
  )
  inspect(
    dump(r1),
    content=(
      #|[1 <- ["OK","2222222222222222222222222222222222222222222222222222222222222222",false,"insufficient permissions"]]
    ),
  )
  // ... and the other user's event is still stored
  let r2 = relay.handle_message(
    "2",
    "[\"REQ\",\"o\",{\"ids\":[\"\{other_id}\"]}]",
  )
  inspect(
    dump(r2).map(fn(s) { head(s, 28) }),
    content=(
      #|[2 <- ["EVENT","o",{"id":"ccc, 2 <- ["EOSE","o"]]
    ),
  )
  // A kind-5 from the author deletes the note; unknown ids are skipped
  let r3 = relay.handle_message(
    "1",
    fake_event_json(
      "3333333333333333333333333333333333333333333333333333333333333333",
      fake_pk,
      1101,
      5,
      "[[\"e\",\"\{fake_id1}\"],[\"e\",\"\{unknown_id}\"]]",
      "",
    ),
  )
  inspect(
    dump(r3),
    content=(
      #|[1 <- ["OK","3333333333333333333333333333333333333333333333333333333333333333",true,""]]
    ),
  )
  // The deleted note is gone
  let r4 = relay.handle_message(
    "2",
    "[\"REQ\",\"d\",{\"ids\":[\"\{fake_id1}\"]}]",
  )
  inspect(
    dump(r4),
    content=(
      #|[2 <- ["EOSE","d"]]
    ),
  )
  // The deletion event itself is stored and queryable
  let r5 = relay.handle_message("2", "[\"REQ\",\"k5\",{\"kinds\":[5]}]")
  inspect(
    dump(r5).map(fn(s) { head(s, 29) }),
    content=(
      #|[2 <- ["EVENT","k5",{"id":"333, 2 <- ["EOSE","k5"]]
    ),
  )
  inspect(
    relay.stats(),
    content=(
      #|events: 2, clients: 1, subscriptions: 3
    ),
  )
}

///|
test "NIP-70 protected events" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  // An event tagged with ["-"] is protected: without NIP-42 AUTH the
  // relay can never accept it.
  let r1 = relay.handle_message(
    "1",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[[\"-\"]]", "secret"),
  )
  inspect(
    dump(r1),
    content=(
      #|[1 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",false,"auth-required: need to authenticate"]]
    ),
  )
  // ... and it is not stored
  let r2 = relay.handle_message(
    "2",
    "[\"REQ\",\"p\",{\"ids\":[\"\{fake_id1}\"]}]",
  )
  inspect(
    dump(r2),
    content=(
      #|[2 <- ["EOSE","p"]]
    ),
  )
  // Only a first element that is exactly "-" marks the event protected:
  // "-x" and ordinary tags are unaffected.
  let r3 = relay.handle_message(
    "1",
    fake_event_json(
      fake_id2,
      fake_pk,
      1001,
      1,
      "[[\"-x\",\"v\"],[\"e\",\"\{fake_id1}\"]]",
      "public",
    ),
  )
  inspect(
    dump(r3),
    content=(
      #|[1 <- ["OK","cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",true,""]]
    ),
  )
}

///|
test "NIP-42 authentication gates NIP-17 gift wraps" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  relay.client_connected("auth", "challenge-1", "wss://relay.example")
  relay.client_connected("anon", "challenge-2", "wss://relay.example")
  let auth_event = "[\"AUTH\",{\"id\":\"" +
    fake_id1 +
    "\",\"pubkey\":\"" +
    fake_pk +
    "\",\"created_at\":100000,\"kind\":22242,\"tags\":[[\"relay\",\"wss://relay.example\"],[\"challenge\",\"challenge-1\"]],\"content\":\"\",\"sig\":\"" +
    fake_sig +
    "\"}]"
  inspect(
    dump(relay.handle_message("auth", auth_event)),
    content=(
      #|[auth <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",true,""]]
    ),
  )
  let _ = relay.handle_message(
    "auth", "[\"REQ\",\"private\",{\"kinds\":[1059],\"limit\":0}]",
  )
  let _ = relay.handle_message(
    "anon", "[\"REQ\",\"private\",{\"kinds\":[1059],\"limit\":0}]",
  )
  let gift = fake_event_json(
    fake_id2,
    fake_pk,
    100000,
    1059,
    "[[\"p\",\"" + fake_pk + "\"]]",
    "gift",
  )
  inspect(
    dump(relay.handle_message("sender", gift)).map(fn(s) { head(s, 20) }),
    content=(
      #|[sender <- ["OK","ccc, auth <- ["EVENT","pr]
    ),
  )
  inspect(
    dump(relay.handle_message("anon", "[\"COUNT\",\"c\",{\"kinds\":[1059]}]")),
    content=(
      #|[anon <- ["COUNT","c",{"count":0}]]
    ),
  )
  inspect(
    dump(relay.handle_message("auth", "[\"COUNT\",\"c\",{\"kinds\":[1059]}]")),
    content=(
      #|[auth <- ["COUNT","c",{"count":1}]]
    ),
  )
}

///|
test "NIP-59 gift wraps never take limit slots or leak through deletion" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  let stranger = "9999999999999999999999999999999999999999999999999999999999999999"
  relay.client_connected("anon", "challenge-1", "wss://relay.example")
  relay.client_connected("rcpt", "challenge-2", "wss://relay.example")
  let auth_event = "[\"AUTH\",{\"id\":\"" +
    fake_id1 +
    "\",\"pubkey\":\"" +
    fake_pk +
    "\",\"created_at\":100000,\"kind\":22242,\"tags\":[[\"relay\",\"wss://relay.example\"],[\"challenge\",\"challenge-2\"]],\"content\":\"\",\"sig\":\"" +
    fake_sig +
    "\"}]"
  let _ = relay.handle_message("rcpt", auth_event)
  // An older public note and a newer gift wrap, both tagged p:fake_pk
  let note_id = "1111111111111111111111111111111111111111111111111111111111111111"
  let _ = relay.handle_message(
    "x",
    fake_event_json(
      note_id,
      stranger,
      1000,
      1,
      "[[\"p\",\"" + fake_pk + "\"]]",
      "note",
    ),
  )
  let _ = relay.handle_message(
    "x",
    fake_event_json(
      fake_id2,
      "7777777777777777777777777777777777777777777777777777777777777777",
      2000,
      1059,
      "[[\"p\",\"" + fake_pk + "\"]]",
      "gift",
    ),
  )
  // Unauthenticated: the hidden gift wrap does not use up the limit
  inspect(
    dump(
      relay.handle_message(
        "anon",
        "[\"REQ\",\"s\",{\"#p\":[\"\{fake_pk}\"],\"limit\":1}]",
      ),
    ).map(fn(s) { head(s, 31) }),
    content=(
      #|[anon <- ["EVENT","s",{"id":"111, anon <- ["EOSE","s"]]
    ),
  )
  inspect(
    dump(
      relay.handle_message(
        "anon",
        "[\"COUNT\",\"c\",{\"#p\":[\"\{fake_pk}\"]}]",
      ),
    ),
    content=(
      #|[anon <- ["COUNT","c",{"count":1}]]
    ),
  )
  // The recipient sees the gift wrap first
  inspect(
    dump(
      relay.handle_message(
        "rcpt",
        "[\"REQ\",\"s\",{\"#p\":[\"\{fake_pk}\"],\"limit\":1}]",
      ),
    ).map(fn(s) { head(s, 31) }),
    content=(
      #|[rcpt <- ["EVENT","s",{"id":"ccc, rcpt <- ["EOSE","s"]]
    ),
  )
  // A stranger's deletion of the gift wrap is answered like an unknown id
  // and leaves it in place
  let r1 = relay.handle_message(
    "x",
    fake_event_json(
      "2222222222222222222222222222222222222222222222222222222222222222",
      stranger,
      3000,
      5,
      "[[\"e\",\"\{fake_id2}\"]]",
      "",
    ),
  )
  let r2 = relay.handle_message(
    "x",
    fake_event_json(
      "3333333333333333333333333333333333333333333333333333333333333333",
      stranger,
      3001,
      5,
      "[[\"e\",\"4444444444444444444444444444444444444444444444444444444444444444\"]]",
      "",
    ),
  )
  let both = dump(r1)
  both.append(dump(r2))
  inspect(
    both,
    content=(
      #|[x <- ["OK","2222222222222222222222222222222222222222222222222222222222222222",true,""], x <- ["OK","3333333333333333333333333333333333333333333333333333333333333333",true,""]]
    ),
  )
  inspect(
    dump(
      relay.handle_message(
        "rcpt",
        "[\"COUNT\",\"c\",{\"ids\":[\"\{fake_id2}\"]}]",
      ),
    ),
    content=(
      #|[rcpt <- ["COUNT","c",{"count":1}]]
    ),
  )
  // The recipient may delete it
  let r3 = relay.handle_message(
    "x",
    fake_event_json(
      "5555555555555555555555555555555555555555555555555555555555555555",
      fake_pk,
      3002,
      5,
      "[[\"e\",\"\{fake_id2}\"]]",
      "",
    ),
  )
  inspect(
    dump(r3),
    content=(
      #|[x <- ["OK","5555555555555555555555555555555555555555555555555555555555555555",true,""]]
    ),
  )
  inspect(
    dump(
      relay.handle_message(
        "rcpt",
        "[\"COUNT\",\"c\",{\"ids\":[\"\{fake_id2}\"]}]",
      ),
    ),
    content=(
      #|[rcpt <- ["COUNT","c",{"count":0}]]
    ),
  )
}

///|
test "NIP-22 created_at limit boundaries" {
  let now : UInt64 = 1752800000
  // Up to 15 minutes into the future is acceptable, beyond is not
  inspect(created_at_in_limits(now, now), content="true")
  inspect(created_at_in_limits(now + 900, now), content="true")
  inspect(created_at_in_limits(now + 901, now), content="false")
  // Up to 3 years into the past is acceptable, beyond is not
  inspect(created_at_in_limits(now - 94608000, now), content="true")
  inspect(created_at_in_limits(now - 94608001, now), content="false")
  // A clock younger than the past limit imposes no lower bound
  inspect(created_at_in_limits(0, 1000), content="true")
}

///|
test "NIP-22 created_at limits through the relay" {
  let config : Config = { ..test_config(), now: fn() { 1752800000 } } // 2025-07-18
  let relay = Relay::new(config, @storage.new_store(100))
  // An event stamped now is accepted
  let r1 = relay.handle_message(
    "1",
    fake_event_json(fake_id1, fake_pk, 1752800000, 1, "[]", "fresh"),
  )
  inspect(
    dump(r1),
    content=(
      #|[1 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",true,""]]
    ),
  )
  // One hour in the future is rejected
  let r2 = relay.handle_message(
    "1",
    fake_event_json(fake_id2, fake_pk, 1752803600, 1, "[]", "future"),
  )
  inspect(
    dump(r2),
    content=(
      #|[1 <- ["OK","cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",false,"invalid: created_at is out of the acceptable range"]]
    ),
  )
  // A timestamp from 2001 is rejected
  let r3 = relay.handle_message(
    "1",
    fake_event_json(
      "5555555555555555555555555555555555555555555555555555555555555555", fake_pk,
      978307200, 1, "[]", "ancient",
    ),
  )
  inspect(
    dump(r3),
    content=(
      #|[1 <- ["OK","5555555555555555555555555555555555555555555555555555555555555555",false,"invalid: created_at is out of the acceptable range"]]
    ),
  )
  inspect(relay.stats(), content="events: 1, clients: 0, subscriptions: 0")
}

///|
test "NIP-40 expiration parsing" {
  let base : @event.Event = {
    id: fake_id1,
    pubkey: fake_pk,
    created_at: 1000,
    kind: 1,
    tags: [],
    content: "",
    sig: fake_sig,
  }
  inspect(base.expiration(), content="None")
  inspect(
    { ..base, tags: [["expiration", "1234"]] }.expiration(),
    content="Some(1234)",
  )
  // Malformed values are ignored; a later well-formed tag still counts
  inspect(
    { ..base, tags: [["expiration", "abc"]] }.expiration(),
    content="None",
  )
  inspect({ ..base, tags: [["expiration", ""]] }.expiration(), content="None")
  inspect({ ..base, tags: [["expiration"]] }.expiration(), content="None")
  inspect(
    { ..base, tags: [["expiration", "-5"], ["expiration", "99"]] }.expiration(),
    content="Some(99)",
  )
  // An event expires at its expiration timestamp, not before
  let ev : @event.Event = { ..base, tags: [["expiration", "2000"]] }
  inspect(ev.is_expired(1999), content="false")
  inspect(ev.is_expired(2000), content="true")
  inspect(base.is_expired(2000), content="false")
}

///|
test "NIP-40 expired events are rejected and stored ones expire" {
  let clock : Ref[UInt64] = Ref::new(2000000)
  let config : Config = { ..test_config(), now: fn() { clock.val } }
  let relay = Relay::new(config, @storage.new_store(100))
  // Subscribe client 1 to everything
  let _ = relay.handle_message("1", "[\"REQ\",\"sub\",{}]")
  // An already-expired event is rejected
  let r1 = relay.handle_message(
    "2",
    fake_event_json(
      fake_id1, fake_pk, 2000000, 1, "[[\"expiration\",\"1000000\"]]", "gone",
    ),
  )
  inspect(
    dump(r1),
    content=(
      #|[2 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",false,"invalid: event has expired"]]
    ),
  )
  // A not-yet-expired event is broadcast normally
  let r2 = relay.handle_message(
    "2",
    fake_event_json(
      fake_id2, fake_pk, 2000000, 1, "[[\"expiration\",\"3000000\"]]", "alive",
    ),
  )
  inspect(
    dump(r2).map(fn(s) { head(s, 20) }),
    content=(
      #|[2 <- ["OK","cccccccc, 1 <- ["EVENT","sub",]
    ),
  )
  // A malformed expiration value is treated as no expiration
  let r3 = relay.handle_message(
    "2",
    fake_event_json(
      "6666666666666666666666666666666666666666666666666666666666666666", fake_pk,
      2000001, 1, "[[\"expiration\",\"oops\"]]", "kept",
    ),
  )
  inspect(
    dump(r3).map(fn(s) { head(s, 20) }),
    content=(
      #|[2 <- ["OK","66666666, 1 <- ["EVENT","sub",]
    ),
  )
  // An event that expires soon is accepted and broadcast
  let r4 = relay.handle_message(
    "2",
    fake_event_json(
      "7777777777777777777777777777777777777777777777777777777777777777", fake_pk,
      2000002, 1, "[[\"expiration\",\"2000100\"]]", "soon",
    ),
  )
  inspect(
    dump(r4).map(fn(s) { head(s, 20) }),
    content=(
      #|[2 <- ["OK","77777777, 1 <- ["EVENT","sub",]
    ),
  )
  // Once it has expired, REQ no longer serves it although it is still stored
  clock.val = 2000200
  let r5 = relay.handle_message(
    "3",
    "[\"REQ\",\"q\",{\"authors\":[\"\{fake_pk}\"]}]",
  )
  inspect(
    dump(r5).map(fn(s) { head(s, 26) }),
    content=(
      #|[3 <- ["EVENT","q",{"id":"6, 3 <- ["EVENT","q",{"id":"c, 3 <- ["EOSE","q"]]
    ),
  )
  inspect(relay.stats(), content="events: 3, clients: 2, subscriptions: 2")
}

///|
test "malformed input" {
  let relay = Relay::new(test_config(), @storage.new_store(100))
  inspect(
    dump(relay.handle_message("1", "not json")),
    content=(
      #|[1 <- ["NOTICE","invalid: unable to parse message"]]
    ),
  )
  inspect(
    dump(relay.handle_message("1", "[\"FOO\",1]")),
    content=(
      #|[1 <- ["NOTICE","invalid: unknown message type"]]
    ),
  )
  inspect(
    dump(relay.handle_message("1", "[\"EVENT\",{\"id\":5}]")),
    content=(
      #|[1 <- ["NOTICE","invalid: missing or invalid id"]]
    ),
  )
  inspect(
    dump(relay.handle_message("1", "[\"REQ\",\"s\",{\"kinds\":[\"x\"]}]")),
    content=(
      #|[1 <- ["CLOSED","s","invalid: kinds: expected an array of numbers"]]
    ),
  )
  // Shape validation still applies even with verify_sigs=false
  inspect(
    dump(
      relay.handle_message(
        "1",
        fake_event_json("zzz", fake_pk, 1000, 1, "[]", "x"),
      ),
    ),
    content=(
      #|[1 <- ["OK","zzz",false,"invalid: id must be 64 lowercase hex characters"]]
    ),
  )
}

///|
test "signature verification with real crypto" {
  let config : Config = {
    host: "127.0.0.1",
    port: 0,
    max_events: 100,
    verify_sigs: true,
    min_pow_difficulty: 0,
    now: fn() { 1751234567 },
  }
  let relay = Relay::new(config, @storage.new_store(100))
  // Build and sign a real event with seckey 3 (BIP-340 test key)
  let seckey = "0000000000000000000000000000000000000000000000000000000000000003"
  let pubkey = match @crypto.pubkey_from_seckey(seckey) {
    Ok(pk) => pk
    Err(e) => fail(e)
  }
  let unsigned : @event.Event = {
    id: "",
    pubkey,
    created_at: 1751234567,
    kind: 1,
    tags: [["t", "test"]],
    content: "hello from MoonBit \"relay\"\n",
    sig: "",
  }
  let id = @crypto.sha256_hex(@crypto.utf8_bytes(unsigned.serialize_for_id()))
  let aux : Array[Int] = []
  for i = 0; i < 32; i = i + 1 {
    aux.push(0)
  }
  let id_bytes = match @crypto.hex_to_bytes(id) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  let sig = match @crypto.schnorr_sign(seckey, id_bytes, aux) {
    Ok(s) => s
    Err(e) => fail(e)
  }
  let signed : @event.Event = { ..unsigned, id, sig }
  let text = "[\"EVENT\"," + signed.to_json().stringify() + "]"
  let r1 = relay.handle_message("1", text)
  inspect(
    dump(r1),
    content=(
      #|[1 <- ["OK","f53047b5bf7fd42b3096c1db2b497bac2c5ad55f00bdc96322c1637b9f6a0d92",true,""]]
    ),
  )
  // Tampered content is rejected (id no longer matches)
  let tampered : @event.Event = { ..signed, content: "tampered" }
  let r2 = relay.handle_message(
    "1",
    "[\"EVENT\"," + tampered.to_json().stringify() + "]",
  )
  inspect(
    dump(r2),
    content=(
      #|[1 <- ["OK","f53047b5bf7fd42b3096c1db2b497bac2c5ad55f00bdc96322c1637b9f6a0d92",false,"invalid: event id does not match content hash"]]
    ),
  )
  // Valid id but signature from the wrong key is rejected
  let wrong_sig = match
    @crypto.schnorr_sign(
      "0000000000000000000000000000000000000000000000000000000000000005", id_bytes,
      aux,
    ) {
    Ok(s) => s
    Err(e) => fail(e)
  }
  let forged : @event.Event = { ..signed, sig: wrong_sig }
  let r3 = relay.handle_message(
    "1",
    "[\"EVENT\"," + forged.to_json().stringify() + "]",
  )
  inspect(
    dump(r3),
    content=(
      #|[1 <- ["OK","f53047b5bf7fd42b3096c1db2b497bac2c5ad55f00bdc96322c1637b9f6a0d92",false,"invalid: bad signature"]]
    ),
  )
}

///|
test "NIP-13 minimum proof of work" {
  let relay = Relay::new(
    { ..test_config(), min_pow_difficulty: 8 },
    @storage.new_store(100),
  )
  // 0xaa... has no leading zero bits
  let weak = relay.handle_message(
    "c1",
    fake_event_json(fake_id1, fake_pk, 1000, 1, "[]", "weak"),
  )
  inspect(
    dump(weak),
    content=(
      #|[c1 <- ["OK","aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",false,"pow: difficulty 0 is less than 8"]]
    ),
  )
  // 0x007f... has 9 leading zero bits
  let strong_id = "007f" + head(fake_id2, 60)
  let strong = relay.handle_message(
    "c1",
    fake_event_json(strong_id, fake_pk, 1001, 1, "[]", "strong"),
  )
  inspect(
    dump(strong),
    content=(
      #|[c1 <- ["OK","007fcccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",true,""]]
    ),
  )
}
