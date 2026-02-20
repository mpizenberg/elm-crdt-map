# elm-loro: Loro CRDT Bindings for Elm via elm-concurrent-task

## Purpose

An Elm package wrapping the [Loro CRDT](https://github.com/loro-dev/loro) Rust/WASM library as composable `ConcurrentTask` values. Provides typed operations on Loro documents and maps, snapshot/update import/export, and version vector tracking. Designed for local-first applications with offline support and multi-device sync.

## Scope

**In scope (elm-concurrent-task based):**
- Document lifecycle: create, destroy
- LoroMap operations: get, set, delete, keys, getAll, toJSON
- Nested map creation (`setContainer`)
- Snapshot export/import (full document binary)
- Incremental update export/import (delta since version)
- Version vector access
- Peer ID configuration
- Transaction wrapper

**Out of scope:**
- LoroList, LoroText, LoroTree, LoroMovableList -- partage only uses LoroMap
- Loro's native subscription/onChange system -- partage doesn't use it
- Encryption -- handled by a separate elm-webcrypto package
- Application-level types (entries, members) -- those are domain code, not library code

---

## Loro CRDT Concepts

**Document (`LoroDoc`)**: The top-level CRDT container. All data lives inside it. Supports snapshot export (full state) and incremental update export (changes since a version).

**Map (`LoroMap`)**: An unordered key-value container where keys are strings and values are either primitives (string, number, bool, null) or nested containers (other LoroMaps). This is the only container type partage uses.

**Version Vector**: An opaque value representing the frontier of operations the document has seen. Used for incremental exports: "give me all operations since this version."

**Peer ID**: A 64-bit integer identifying this client. Must be stable across sessions for a given device to ensure correct CRDT semantics.

**Import**: Applying a snapshot or incremental update from another peer. After import, all map handles must be re-acquired.

---

## Data Structures in Partage

Partage uses 8 top-level LoroMaps. Each map key is a UUID string, and each value is a nested LoroMap with typed fields:

### 1. `entries` -- Expense/transfer records

```
Key: Entry UUID
Value (nested LoroMap):
  id            : String      -- Entry UUID
  groupId       : String      -- Group this entry belongs to
  type          : String      -- "expense" | "transfer"
  version       : Int         -- Schema/lifecycle version (incremented on modify/delete)
  keyVersion    : Int         -- Group key version used to encrypt payload
  previousVersionId : String? -- Links to prior version (modification chain)
  rootId        : String?     -- Root entry ID of modification chain
  createdAt     : Int         -- Unix timestamp (ms)
  createdBy     : String      -- Public key hash of creator
  modifiedAt    : Int?        -- Unix timestamp of modification
  modifiedBy    : String?     -- Public key hash of modifier
  deletedAt     : Int?        -- Unix timestamp of soft-delete
  deletedBy     : String?     -- Public key hash of deleter
  status        : String      -- "active" | "deleted"
  encryptedPayload : String   -- Base64(JSON({ciphertext: number[], iv: number[]}))
```

### 2. `members` -- Group members

```
Key: Member ID (public key hash or UUID for virtual members)
Value:
  id        : String
  name      : String
  publicKey : String?     -- Base64 serialized public key (absent for virtual members)
  joinedAt  : Int         -- Unix timestamp
  leftAt    : Int?        -- Unix timestamp
  status    : String      -- "active" | "departed"
  isVirtual : Bool?       -- true for name-only virtual members
  addedBy   : String?     -- Public key hash of who added the virtual member
```

### 3. `memberAliases` -- Legacy alias system

```
Key: New member ID
Value:
  newMemberId      : String
  existingMemberId : String
  linkedAt         : Int
  linkedBy         : String
```

### 4. `memberEvents` -- Event-sourced member state

```
Key: Event UUID
Value (common fields):
  id        : String
  type      : String    -- "member_created" | "member_renamed" | "member_retired" | "member_unretired" | "member_replaced"
  memberId  : String
  timestamp : Int
  actorId   : String

Type-specific fields:
  member_created:  name : String, isVirtual : Bool, publicKey : String?
  member_renamed:  previousName : String, newName : String
  member_retired:  (none)
  member_unretired: (none)
  member_replaced: replacedById : String
```

### 5. `groupMetadata` -- Encrypted group info

```
Key: Group ID
Value:
  timestamp        : Int
  encryptedPayload : String   -- Decrypts to { name, subtitle, description, links }
```

### 6. `groupMetadataEvents` -- Metadata change log

```
Key: Event UUID
Value:
  id           : String
  type         : String    -- "group_metadata_updated"
  groupId      : String
  timestamp    : Int
  actorId      : String
  name         : String    -- New group name
  previousName : String    -- Old group name
  subtitle     : String?
  description  : String?
  links        : String?   -- JSON.stringify(Array<{label, url}>)
```

### 7. `memberMetadata` -- Encrypted per-member info

```
Key: Root member ID (canonical, resolved through replacement chain)
Value:
  timestamp        : Int
  encryptedPayload : String   -- Decrypts to { phone, payment, info }
```

### 8. `settlementPreferences` -- Per-user payment preferences

```
Key: User ID
Value:
  preferredRecipients : String   -- JSON.stringify(string[]) of member IDs
  updatedAt           : Int
```

---

## Two-Layer Encryption Architecture

The key design insight: CRDT metadata stays unencrypted (so Loro can merge), while sensitive payload is encrypted.

**Unencrypted (visible to CRDT merge and the server):**
- Entry: `id`, `groupId`, `type`, `version`, `keyVersion`, `previousVersionId`, `rootId`, `createdAt`, `createdBy`, `modifiedAt`, `modifiedBy`, `deletedAt`, `deletedBy`, `status`
- Member events: all fields (names, types, timestamps)
- Group metadata events: event tracking fields

**Encrypted (AES-256-GCM, opaque to server):**
- Entry: all financial details in `encryptedPayload` (description, amounts, currency, payers, beneficiaries)
- Group metadata: name, subtitle, description, links in `encryptedPayload`
- Member metadata: phone, payment info, notes in `encryptedPayload`

This architecture means the Elm Loro wrapper does not need to know about encryption. It stores and retrieves `encryptedPayload` as an opaque string. The application layer handles encrypt/decrypt using the separate webcrypto package.

---

## Elm API Design

### Module: `Loro`

```elm
module Loro exposing
    ( Doc, Map, Version
    , create, destroy
    , getMap
    , getVersion
    , setPeerId
    , transact
    , Error(..)
    )
```

#### Types

```elm
{-| Opaque handle to a Loro document instance in JS. -}
type Doc
    = Doc String


{-| Opaque handle to a top-level LoroMap in a document.
The String parameter is the map name (e.g. "entries", "members").
-}
type Map
    = Map { docId : String, name : String }


{-| Opaque Loro version vector.
Used for incremental exports: "give me changes since this version."
Internally a JSON value that round-trips through JS.
-}
type Version
    = Version Encode.Value


{-| Errors from Loro operations. -}
type Error
    = DocumentNotFound
    | MapNotFound String
    | KeyNotFound String
    | ImportFailed String
    | ExportFailed String
    | InternalError String
```

#### Functions

```elm
{-| Create a new Loro document. Optionally set a peer ID for stable identity.
The peer ID is a string that gets hashed to a 64-bit BigInt internally.
-}
create : Maybe String -> ConcurrentTask Never Doc


{-| Destroy a Loro document and free its memory in JS. -}
destroy : Doc -> ConcurrentTask Never ()


{-| Get a named top-level map from the document.
Creates the map if it doesn't exist (Loro maps are created on first access).
-}
getMap : Doc -> String -> ConcurrentTask Never Map


{-| Get the current version vector of the document's operation log. -}
getVersion : Doc -> ConcurrentTask Never Version


{-| Set the peer ID for a document. The string is hashed to a 63-bit BigInt. -}
setPeerId : Doc -> String -> ConcurrentTask Never ()


{-| Execute a batch of operations in a transaction.
Takes a list of map operations to execute atomically.
-}
transact : Doc -> List MapOp -> ConcurrentTask Error ()
```

### Module: `Loro.Map`

```elm
module Loro.Map exposing
    ( get, getString, getInt, getFloat, getBool
    , set, setString, setInt, setFloat, setBool
    , setNested, getNested
    , delete
    , keys, getAll, toJson
    , MapOp
    )
```

#### Types

```elm
{-| A map operation, used with `Loro.transact` for batched mutations. -}
type MapOp
    = Set Map String Encode.Value
    | SetNested Map String (List ( String, Encode.Value ))
    | Delete Map String
```

#### Primitive Operations

```elm
{-| Get a value from a map by key. Returns the raw JSON value. -}
get : Map -> String -> ConcurrentTask Error Decode.Value


{-| Get a string value. -}
getString : Map -> String -> ConcurrentTask Error String


{-| Get an int value. -}
getInt : Map -> String -> ConcurrentTask Error Int


{-| Set a value on a map. -}
set : Map -> String -> Encode.Value -> ConcurrentTask Error ()


{-| Convenience: set a string value. -}
setString : Map -> String -> String -> ConcurrentTask Error ()


{-| Convenience: set an int value. -}
setInt : Map -> String -> Int -> ConcurrentTask Error ()
```

#### Nested Map Operations

```elm
{-| Create a nested LoroMap inside a parent map at the given key.
Sets all the provided key-value pairs on the nested map.
Returns a Map handle to the nested map.

    Loro.Map.setNested entriesMap entryId
        [ ( "id", Encode.string entryId )
        , ( "groupId", Encode.string groupId )
        , ( "type", Encode.string "expense" )
        , ( "status", Encode.string "active" )
        , ( "encryptedPayload", Encode.string payload )
        ]

-}
setNested :
    Map
    -> String
    -> List ( String, Encode.Value )
    -> ConcurrentTask Error Map


{-| Get a nested LoroMap from a parent map at the given key. -}
getNested : Map -> String -> ConcurrentTask Error Map
```

#### Bulk Operations

```elm
{-| Get all keys in a map. -}
keys : Map -> ConcurrentTask Never (List String)


{-| Get all entries as a JSON object (calls LoroMap.toJSON()). -}
toJson : Map -> ConcurrentTask Never Decode.Value


{-| Get all entries as key-value pairs.
Each value is a JSON object representing the nested LoroMap.
-}
getAll : Map -> ConcurrentTask Never (List ( String, Decode.Value ))
```

### Module: `Loro.Sync`

```elm
module Loro.Sync exposing
    ( exportSnapshot
    , importSnapshot
    , exportUpdate
    , importUpdate
    , exportUpdateFrom
    )
```

#### Functions

```elm
{-| Export the full document as a binary snapshot.
Returns raw bytes suitable for storage in IndexedDB or transmission.
-}
exportSnapshot : Doc -> ConcurrentTask Error (List Int)


{-| Import a full snapshot. After import, all Map handles are invalidated
and must be re-acquired via `Loro.getMap`.
-}
importSnapshot : Doc -> List Int -> ConcurrentTask Error ()


{-| Export an incremental update containing all changes since the given version.
If version is Nothing, exports all changes (equivalent to a snapshot).
Returns raw bytes.
-}
exportUpdate : Doc -> Maybe Version -> ConcurrentTask Error (List Int)


{-| Export an incremental update from a specific version vector. -}
exportUpdateFrom : Doc -> Version -> ConcurrentTask Error (List Int)


{-| Import an incremental update from a remote peer.
After import, all Map handles are invalidated and must be re-acquired.
-}
importUpdate : Doc -> List Int -> ConcurrentTask Error ()
```

**Note on binary data**: Loro snapshots and updates are `Uint8Array` in JS. Since Elm ports cannot transfer binary directly, we use `List Int` (array of byte values) as the wire format. The JS companion converts between `Uint8Array` and `Array<number>`. For storage/transmission, the application can Base64-encode via `PocketBase.Encode.bytesToBase64`.

---

## JS Companion Design

```javascript
// js/src/index.js
import { LoroDoc, LoroMap } from "loro-crdt";

export function createTasks() {
  const docs = new Map();   // docId -> LoroDoc
  const maps = new Map();   // mapKey -> LoroMap (mapKey = `${docId}:${mapName}`)
  let nextDocId = 0;

  // Hash a string to a 63-bit positive BigInt (Loro requires numeric peer IDs)
  function hashToPeerId(str) {
    let hash = BigInt(0);
    for (let i = 0; i < str.length; i++) {
      hash = (hash * BigInt(31) + BigInt(str.charCodeAt(i))) & BigInt("0x7FFFFFFFFFFFFFFF");
    }
    return hash || BigInt(1); // avoid 0
  }

  function getDoc(docId) {
    const doc = docs.get(docId);
    if (!doc) return { error: "DOC_NOT_FOUND" };
    return doc;
  }

  function getMapHandle(docId, mapName) {
    const key = `${docId}:${mapName}`;
    let handle = maps.get(key);
    if (!handle) {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      handle = doc.getMap(mapName);
      maps.set(key, handle);
    }
    return handle;
  }

  // After import, all map handles must be refreshed
  function refreshAllMaps(docId) {
    const doc = docs.get(docId);
    if (!doc) return;
    for (const [key, _] of maps) {
      if (key.startsWith(docId + ":")) {
        const mapName = key.split(":")[1];
        maps.set(key, doc.getMap(mapName));
      }
    }
  }

  return {
    // --- Document lifecycle ---

    "loro:create": ({ peerId }) => {
      const id = String(nextDocId++);
      const doc = new LoroDoc();
      if (peerId) doc.setPeerId(hashToPeerId(peerId));
      docs.set(id, doc);
      return id;
    },

    "loro:destroy": ({ docId }) => {
      docs.delete(docId);
      // Clean up associated map handles
      for (const key of maps.keys()) {
        if (key.startsWith(docId + ":")) maps.delete(key);
      }
    },

    "loro:getMap": ({ docId, name }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      const handle = doc.getMap(name);
      const key = `${docId}:${name}`;
      maps.set(key, handle);
      return { docId, name };
    },

    "loro:getVersion": ({ docId }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      const version = doc.oplogVersion();
      // Convert Map to plain object for JSON serialization
      if (version instanceof Map) return Object.fromEntries(version);
      return version;
    },

    "loro:setPeerId": ({ docId, peerId }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      doc.setPeerId(hashToPeerId(peerId));
    },

    // --- Map operations ---

    "loro:map:get": ({ docId, mapName, key }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      const value = handle.get(key);
      if (value === undefined) return { error: "KEY_NOT_FOUND:" + key };
      if (value instanceof LoroMap) return value.toJSON();
      return value;
    },

    "loro:map:set": ({ docId, mapName, key, value }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      handle.set(key, value);
    },

    "loro:map:setNested": ({ docId, mapName, key, fields }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      const nested = handle.setContainer(key, new LoroMap());
      for (const [k, v] of Object.entries(fields)) {
        nested.set(k, v);
      }
      return { docId, name: `${mapName}.${key}` };
    },

    "loro:map:getNested": ({ docId, mapName, key }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      const value = handle.get(key);
      if (!(value instanceof LoroMap)) return { error: "KEY_NOT_FOUND:" + key };
      return { docId, name: `${mapName}.${key}` };
    },

    "loro:map:delete": ({ docId, mapName, key }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      handle.delete(key);
    },

    "loro:map:keys": ({ docId, mapName }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      return Array.from(handle.keys());
    },

    "loro:map:toJson": ({ docId, mapName }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      return handle.toJSON();
    },

    "loro:map:getAll": ({ docId, mapName }) => {
      const handle = getMapHandle(docId, mapName);
      if (handle.error) return handle;
      const result = {};
      for (const key of handle.keys()) {
        const value = handle.get(key);
        result[key] = value instanceof LoroMap ? value.toJSON() : value;
      }
      return result;
    },

    // --- Sync operations ---

    "loro:exportSnapshot": ({ docId }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      try {
        const bytes = doc.export({ mode: "snapshot" });
        return Array.from(bytes);
      } catch (e) {
        return { error: "EXPORT_FAILED:" + e.message };
      }
    },

    "loro:importSnapshot": ({ docId, bytes }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      try {
        doc.import(new Uint8Array(bytes));
        refreshAllMaps(docId);
      } catch (e) {
        return { error: "IMPORT_FAILED:" + e.message };
      }
    },

    "loro:exportUpdate": ({ docId, fromVersion }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      try {
        const opts = fromVersion
          ? { mode: "update", from: fromVersion }
          : { mode: "snapshot" };
        const bytes = doc.export(opts);
        return Array.from(bytes);
      } catch (e) {
        return { error: "EXPORT_FAILED:" + e.message };
      }
    },

    "loro:importUpdate": ({ docId, bytes }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      try {
        doc.import(new Uint8Array(bytes));
        refreshAllMaps(docId);
      } catch (e) {
        return { error: "IMPORT_FAILED:" + e.message };
      }
    },

    // --- Transaction ---

    "loro:transact": ({ docId, ops }) => {
      const doc = getDoc(docId);
      if (doc.error) return doc;
      const fn = () => {
        for (const op of ops) {
          const handle = getMapHandle(docId, op.mapName);
          if (handle.error) throw new Error(handle.error);
          switch (op.type) {
            case "set":
              handle.set(op.key, op.value);
              break;
            case "setNested": {
              const nested = handle.setContainer(op.key, new LoroMap());
              for (const [k, v] of Object.entries(op.fields)) nested.set(k, v);
              break;
            }
            case "delete":
              handle.delete(op.key);
              break;
          }
        }
      };
      if (typeof doc.transact === "function") {
        doc.transact(fn);
      } else {
        fn();
      }
    },
  };
}
```

---

## Error Protocol

### Wire Format

| JS returns | Elm sees |
|---|---|
| `"abc"` / `42` / `{...}` | `Success value` |
| `{ error: "DOC_NOT_FOUND" }` | `Error DocumentNotFound` |
| `{ error: "KEY_NOT_FOUND:mykey" }` | `Error (KeyNotFound "mykey")` |
| `{ error: "IMPORT_FAILED:corrupt" }` | `Error (ImportFailed "corrupt")` |
| `{ error: "EXPORT_FAILED:msg" }` | `Error (ExportFailed "msg")` |

### Elm Error Decoder

```elm
errorDecoder : Decode.Decoder Error
errorDecoder =
    Decode.string
        |> Decode.andThen
            (\err ->
                if err == "DOC_NOT_FOUND" then
                    Decode.succeed DocumentNotFound
                else
                    case splitOnce ":" err of
                        Just ( "MAP_NOT_FOUND", name ) -> Decode.succeed (MapNotFound name)
                        Just ( "KEY_NOT_FOUND", key ) -> Decode.succeed (KeyNotFound key)
                        Just ( "IMPORT_FAILED", msg ) -> Decode.succeed (ImportFailed msg)
                        Just ( "EXPORT_FAILED", msg ) -> Decode.succeed (ExportFailed msg)
                        _ -> Decode.succeed (InternalError err)
            )
```

---

## Usage Example: Creating an Entry in Partage

```elm
import ConcurrentTask exposing (ConcurrentTask)
import Loro
import Loro.Map
import Loro.Sync
import Json.Encode as Encode


{-| Create a new expense entry in the Loro document.
The encryptedPayload has already been produced by the webcrypto layer.
-}
createEntry :
    Loro.Doc
    -> Loro.Map  -- the "entries" map
    -> { id : String
       , groupId : String
       , createdBy : String
       , encryptedPayload : String
       , keyVersion : Int
       }
    -> ConcurrentTask Loro.Error ()
createEntry doc entriesMap entry =
    Loro.Map.setNested entriesMap entry.id
        [ ( "id", Encode.string entry.id )
        , ( "groupId", Encode.string entry.groupId )
        , ( "type", Encode.string "expense" )
        , ( "version", Encode.int 1 )
        , ( "keyVersion", Encode.int entry.keyVersion )
        , ( "createdAt", Encode.int (Time.posixToMillis now) )
        , ( "createdBy", Encode.string entry.createdBy )
        , ( "status", Encode.string "active" )
        , ( "encryptedPayload", Encode.string entry.encryptedPayload )
        ]
        |> ConcurrentTask.map (\_ -> ())
```

## Usage Example: Sync Flow

```elm
{-| Push local changes to the server.
1. Export incremental update from Loro
2. Base64-encode for PocketBase
3. Push to server
4. Save snapshot to IndexedDB
-}
pushChanges :
    Loro.Doc
    -> Loro.Version
    -> PocketBase.Client
    -> String  -- groupId
    -> String  -- actorId
    -> ConcurrentTask Error ()
pushChanges doc lastVersion pbClient groupId actorId =
    -- Export only changes since last saved version
    Loro.Sync.exportUpdateFrom doc lastVersion
        |> ConcurrentTask.andThen
            (\bytes ->
                PocketBase.Encode.bytesToBase64 (Bytes.fromList bytes)
                    |> ConcurrentTask.andThen
                        (\base64 ->
                            PocketBase.Collection.create pbClient
                                { collection = "loro_updates"
                                , body =
                                    Encode.object
                                        [ ( "groupId", Encode.string groupId )
                                        , ( "timestamp", Encode.int (Time.posixToMillis now) )
                                        , ( "actorId", Encode.string actorId )
                                        , ( "updateData", Encode.string base64 )
                                        ]
                                , decoder = Decode.succeed ()
                                }
                        )
            )
        |> ConcurrentTask.map (\_ -> ())


{-| Apply a remote update received via real-time subscription.
1. Base64-decode the update bytes
2. Import into Loro document
3. Re-acquire map handles (they're invalidated by import)
-}
applyRemoteUpdate :
    Loro.Doc
    -> String  -- base64-encoded update data
    -> ConcurrentTask Error ()
applyRemoteUpdate doc base64 =
    PocketBase.Encode.base64ToBytes base64
        |> ConcurrentTask.andThen
            (\bytes ->
                Loro.Sync.importUpdate doc (Bytes.toList bytes)
            )
```

---

## Key Architectural Decisions

1. **Map handles are lightweight identifiers, not live objects.** Since Loro invalidates internal state on import, the Elm `Map` type is just `{ docId, name }`. The JS companion re-acquires the actual `LoroMap` reference as needed.

2. **Binary data uses `List Int` wire format.** Loro exports `Uint8Array`, but Elm ports only support JSON. Converting to `Array<number>` is the simplest approach. For large snapshots, the application should Base64-encode before storing.

3. **Transactions are batched operations.** Rather than exposing Loro's callback-based `transact()`, the Elm API accepts a `List MapOp` that gets executed atomically in JS. This avoids complex callback marshalling.

4. **No Loro-level subscriptions.** Partage doesn't use `loro.subscribe()`. Change notification flows through PocketBase real-time (SSE) and the application's sync layer. This simplifies the library significantly.

5. **Encryption is not the library's concern.** The `encryptedPayload` field is an opaque string from Loro's perspective. The two-layer encryption architecture means the Loro library only sees strings, ints, and bools -- never sensitive data.
