# elm-crdt

Pure Elm [LWW-Map](https://en.wikipedia.org/wiki/Conflict-free_replicated_data_type#LWW-Element-Set) CRDT with delta sync. No ports, no JS interop — all map operations are synchronous pure functions.

## Install

```
elm install mpizenberg/elm-crdt
```

## Quick start

```elm
import Crdt exposing (Doc, Value(..))

-- Create a document with a unique peer ID
doc =
    Crdt.empty "peer-1"
        |> Crdt.set "users" "alice" (VString "online")
        |> Crdt.set "users" "bob" (VString "away")

-- Read
Crdt.get "users" "alice" doc       -- Just (VString "online")
Crdt.keys "users" doc              -- ["alice", "bob"]
Crdt.getAll "users" doc            -- [("alice", VString "online"), ("bob", VString "away")]

-- Delete (writes a tombstone internally)
doc2 = Crdt.delete "users" "bob" doc
Crdt.get "users" "bob" doc2        -- Nothing
Crdt.keys "users" doc2             -- ["alice"]
```

## Merging

Concurrent edits from different peers merge automatically. Conflicts are resolved by highest Lamport timestamp, with peer ID as tiebreaker.

```elm
local =
    Crdt.empty "peer-1"
        |> Crdt.set "users" "alice" (VString "online")

remote =
    Crdt.empty "peer-2"
        |> Crdt.set "users" "bob" (VString "away")

merged = Crdt.merge local remote

Crdt.keys "users" merged  -- ["alice", "bob"]
```

`merge` is commutative, associative, and idempotent.

## Delta sync

Instead of sending full state, exchange only the entries the other peer hasn't seen:

```elm
-- Peer A has some state, peer B has some state.
-- B tells A its version:
remoteVersion = Crdt.version peerBDoc

-- A computes a delta for B:
delta = Crdt.encodeDelta remoteVersion peerADoc

-- Send `delta` over the network (it's a Json.Encode.Value).
-- B applies it:
case Crdt.applyDelta delta peerBDoc of
    Ok updatedDoc -> ...
    Err errorMsg -> ...
```

## Snapshots

Save and restore full document state as JSON:

```elm
-- Save
json = Crdt.encodeSnapshot doc

-- Restore (use withPeerId to assign a fresh identity)
case Json.Decode.decodeValue Crdt.decodeSnapshot json of
    Ok restored ->
        restored |> Crdt.withPeerId "new-peer-id"

    Err err ->
        ...
```

## Nested maps

Store structured records as atomic values. LWW resolves on the entire nested map, not per-field.

```elm
doc
    |> Crdt.setNested "users" "alice"
        [ ( "name", VString "Alice" )
        , ( "age", VInt 30 )
        ]

Crdt.getNested "users" "alice" doc
-- Just [("name", VString "Alice"), ("age", VInt 30)]
```

## API reference

| Function         | Signature                                                 |
| ---------------- | --------------------------------------------------------- |
| `empty`          | `String -> Doc`                                           |
| `withPeerId`     | `String -> Doc -> Doc`                                    |
| `get`            | `String -> String -> Doc -> Maybe Value`                  |
| `getNested`      | `String -> String -> Doc -> Maybe (List (String, Value))` |
| `getAll`         | `String -> Doc -> List (String, Value)`                   |
| `keys`           | `String -> Doc -> List String`                            |
| `set`            | `String -> String -> Value -> Doc -> Doc`                 |
| `setNested`      | `String -> String -> List (String, Value) -> Doc -> Doc`  |
| `delete`         | `String -> String -> Doc -> Doc`                          |
| `merge`          | `Doc -> Doc -> Doc`                                       |
| `version`        | `Doc -> Version`                                          |
| `encodeSnapshot` | `Doc -> Encode.Value`                                     |
| `decodeSnapshot` | `Decoder Doc`                                             |
| `encodeDelta`    | `Version -> Doc -> Encode.Value`                          |
| `applyDelta`     | `Decode.Value -> Doc -> Result String Doc`                |

### Value type

```elm
type Value
    = VString String
    | VInt Int
    | VFloat Float
    | VBool Bool
    | VNull
    | VMap (List ( String, Value ))
```

## Design decisions

- **LWW conflict resolution**: highest `(lamport, peerId)` wins. Ties broken by lexicographically higher peer ID.
- **Delete = tombstone**: deleting a key writes `VNull` internally, preserving CRDT metadata for correct conflict resolution. User-facing API hides tombstones.
- **Nested maps are atomic**: `setNested` stores the whole nested map as one entry. This is intentional — it matches use cases where records are always written as a whole.
- **Single global Lamport clock** per document, incremented on every write.
- **Tagged JSON encoding**: `VInt 42` encodes as `{"type":"int","v":42}` to preserve the Int/Float distinction across JSON round-trips.
- **No dependencies** beyond `elm/core` and `elm/json`.

## License

BSD-3-Clause
