module CrdtMap exposing
    ( Doc, Value(..), Version
    , empty, withPeerId
    , get, getNested, getAll, keys
    , set, setNested, delete
    , merge
    , version, encodeSnapshot, decodeSnapshot, encodeDelta, applyDelta
    )

{-| Pure Elm LWW-Map CRDT with delta sync.

@docs Doc, Value, Version

@docs empty, withPeerId

@docs get, getNested, getAll, keys

@docs set, setNested, delete

@docs merge

@docs version, encodeSnapshot, decodeSnapshot, encodeDelta, applyDelta

-}

import CrdtMap.Internal as Internal
import Dict
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode



-- TYPES


{-| An opaque CRDT document containing one or more named LWW-Maps.
-}
type Doc
    = Doc Internal.DocState


{-| Values that can be stored in a CRDT map.
-}
type Value
    = VString String
    | VInt Int
    | VFloat Float
    | VBool Bool
    | VNull
    | VMap (List ( String, Value ))


{-| An opaque version vector representing the causal state of a document.
Used for delta sync to determine which entries a remote peer has not yet seen.
-}
type Version
    = Version Internal.VersionVector



-- INTERNAL CONVERSIONS


toInternalValue : Value -> Internal.Value
toInternalValue value =
    case value of
        VString s ->
            Internal.VString s

        VInt i ->
            Internal.VInt i

        VFloat f ->
            Internal.VFloat f

        VBool b ->
            Internal.VBool b

        VNull ->
            Internal.VNull

        VMap pairs ->
            Internal.VMap (List.map (\( k, v ) -> ( k, toInternalValue v )) pairs)


fromInternalValue : Internal.Value -> Value
fromInternalValue value =
    case value of
        Internal.VString s ->
            VString s

        Internal.VInt i ->
            VInt i

        Internal.VFloat f ->
            VFloat f

        Internal.VBool b ->
            VBool b

        Internal.VNull ->
            VNull

        Internal.VMap pairs ->
            VMap (List.map (\( k, v ) -> ( k, fromInternalValue v )) pairs)



-- CREATION


{-| Create an empty document with the given peer ID.

    doc =
        empty "peer-1"

-}
empty : String -> Doc
empty peerId =
    Doc
        { peerId = peerId
        , lamport = 0
        , maps = Dict.empty
        , versionVector = Dict.empty
        }


{-| Change the peer ID of a document.
Useful after restoring from a snapshot when you need a fresh identity.

    doc |> withPeerId "new-peer-id"

-}
withPeerId : String -> Doc -> Doc
withPeerId newPeerId (Doc state) =
    Doc { state | peerId = newPeerId }



-- READ OPERATIONS


{-| Get a value from a named map by key.
Returns `Nothing` for deleted (tombstoned) or missing entries.

    get "users" "alice" doc

-}
get : String -> String -> Doc -> Maybe Value
get mapName key (Doc state) =
    Dict.get mapName state.maps
        |> Maybe.andThen (Dict.get key)
        |> Maybe.andThen
            (\entry ->
                case entry.value of
                    Internal.VNull ->
                        Nothing

                    v ->
                        Just (fromInternalValue v)
            )


{-| Get a nested map value, unwrapping `VMap` into a list of pairs.
Returns `Nothing` if the entry is missing, deleted, or not a `VMap`.

    getNested "users" "alice" doc
    -- Just [("name", VString "Alice"), ("age", VInt 30)]

-}
getNested : String -> String -> Doc -> Maybe (List ( String, Value ))
getNested mapName key doc =
    case get mapName key doc of
        Just (VMap pairs) ->
            Just pairs

        _ ->
            Nothing


{-| Get all live (non-tombstoned) entries from a named map as key-value pairs.

    getAll "users" doc
    -- [("alice", VString "online"), ("bob", VString "away")]

-}
getAll : String -> Doc -> List ( String, Value )
getAll mapName (Doc state) =
    case Dict.get mapName state.maps of
        Nothing ->
            []

        Just crdtMap ->
            Dict.toList crdtMap
                |> List.filterMap
                    (\( key, entry ) ->
                        case entry.value of
                            Internal.VNull ->
                                Nothing

                            v ->
                                Just ( key, fromInternalValue v )
                    )


{-| Get all live (non-tombstoned) keys from a named map.

    keys "users" doc
    -- ["alice", "bob"]

-}
keys : String -> Doc -> List String
keys mapName (Doc state) =
    case Dict.get mapName state.maps of
        Nothing ->
            []

        Just crdtMap ->
            Dict.toList crdtMap
                |> List.filterMap
                    (\( key, entry ) ->
                        case entry.value of
                            Internal.VNull ->
                                Nothing

                            _ ->
                                Just key
                    )



-- WRITE OPERATIONS


{-| Set a value in a named map. Increments the lamport clock.

    doc |> set "users" "alice" (VString "online")

-}
set : String -> String -> Value -> Doc -> Doc
set mapName key value (Doc state) =
    let
        newLamport =
            state.lamport + 1

        entry =
            { value = toInternalValue value
            , lamport = newLamport
            , peerId = state.peerId
            }

        currentMap =
            Dict.get mapName state.maps |> Maybe.withDefault Dict.empty

        updatedMap =
            Dict.insert key entry currentMap

        newVV =
            Dict.insert state.peerId newLamport state.versionVector
    in
    Doc
        { state
            | lamport = newLamport
            , maps = Dict.insert mapName updatedMap state.maps
            , versionVector = newVV
        }


{-| Set a nested map value. Sugar for `set` with `VMap`.

    doc |> setNested "users" "alice" [ ( "name", VString "Alice" ), ( "age", VInt 30 ) ]

-}
setNested : String -> String -> List ( String, Value ) -> Doc -> Doc
setNested mapName key pairs doc =
    set mapName key (VMap pairs) doc


{-| Delete a key from a named map by writing a VNull tombstone.
The tombstone preserves CRDT metadata for correct conflict resolution.

    doc |> delete "users" "alice"

-}
delete : String -> String -> Doc -> Doc
delete mapName key doc =
    set mapName key VNull doc



-- MERGE


{-| Merge two documents. The result contains all entries from both,
with conflicts resolved by highest (lamport, peerId).

This operation is commutative, associative, and idempotent.
The local document's peerId is preserved.

    merged =
        merge localDoc remoteDoc

-}
merge : Doc -> Doc -> Doc
merge (Doc stateA) (Doc stateB) =
    let
        mergedMaps =
            Internal.dictUnionWith Internal.mergeCrdtMaps stateA.maps stateB.maps

        mergedVV =
            Internal.maxVersionVector stateA.versionVector stateB.versionVector

        mergedLamport =
            max stateA.lamport stateB.lamport
    in
    Doc
        { peerId = stateA.peerId
        , lamport = mergedLamport
        , maps = mergedMaps
        , versionVector = mergedVV
        }



-- VERSION & SYNC


{-| Get the version vector of a document.
-}
version : Doc -> Version
version (Doc state) =
    Version state.versionVector


{-| Encode the full document state as JSON for storage.
-}
encodeSnapshot : Doc -> Encode.Value
encodeSnapshot (Doc state) =
    Internal.encodeDocState state


{-| Decode a document from a JSON snapshot.
-}
decodeSnapshot : Decoder Doc
decodeSnapshot =
    Internal.decodeDocState |> Decode.map Doc


{-| Encode only the entries that a remote peer has not yet seen,
based on the remote's version vector.

    delta =
        encodeDelta remoteVersion localDoc

-}
encodeDelta : Version -> Doc -> Encode.Value
encodeDelta (Version remoteVV) (Doc state) =
    let
        filterMap : Internal.CrdtMap -> Internal.CrdtMap
        filterMap crdtMap =
            Dict.filter
                (\_ entry ->
                    let
                        remoteClock =
                            Dict.get entry.peerId remoteVV |> Maybe.withDefault 0
                    in
                    entry.lamport > remoteClock
                )
                crdtMap

        filteredMaps =
            Dict.map (\_ crdtMap -> filterMap crdtMap) state.maps
                |> Dict.filter (\_ crdtMap -> not (Dict.isEmpty crdtMap))
    in
    Encode.object
        [ ( "maps", Internal.encodeMaps filteredMaps )
        , ( "versionVector", Internal.encodeVersionVector state.versionVector )
        , ( "lamport", Encode.int state.lamport )
        ]


{-| Apply a received delta to the local document.
Merges the delta entries using LWW conflict resolution.

    case applyDelta deltaJson localDoc of
        Ok updatedDoc -> ...
        Err errorMsg -> ...

-}
applyDelta : Decode.Value -> Doc -> Result String Doc
applyDelta deltaJson (Doc state) =
    let
        deltaDecoder =
            Decode.map3 (\maps vv lamport -> { maps = maps, versionVector = vv, lamport = lamport })
                (Decode.field "maps" Internal.decodeMaps)
                (Decode.field "versionVector" Internal.decodeVersionVector)
                (Decode.field "lamport" Decode.int)
    in
    case Decode.decodeValue deltaDecoder deltaJson of
        Err err ->
            Err (Decode.errorToString err)

        Ok delta ->
            let
                mergedMaps =
                    Internal.dictUnionWith Internal.mergeCrdtMaps state.maps delta.maps

                mergedVV =
                    Internal.maxVersionVector state.versionVector delta.versionVector

                mergedLamport =
                    max state.lamport delta.lamport
            in
            Ok
                (Doc
                    { peerId = state.peerId
                    , lamport = mergedLamport
                    , maps = mergedMaps
                    , versionVector = mergedVV
                    }
                )
