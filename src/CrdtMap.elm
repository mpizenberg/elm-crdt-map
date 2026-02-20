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

import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode



-- TYPES


{-| An opaque CRDT document containing one or more named LWW-Maps.
-}
type Doc
    = Doc DocState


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
    = Version VersionVector


type alias Entry =
    { value : Value
    , lamport : Int
    , peerId : String
    }


type alias LwwMap =
    Dict String Entry


type alias VersionVector =
    Dict String Int


type alias DocState =
    { peerId : String
    , lamport : Int
    , maps : Dict String LwwMap
    , versionVector : VersionVector
    }



-- INTERNAL HELPERS


dictUnionWith : (a -> a -> a) -> Dict comparable a -> Dict comparable a -> Dict comparable a
dictUnionWith resolve left right =
    Dict.foldl
        (\key rVal acc ->
            case Dict.get key acc of
                Just lVal ->
                    Dict.insert key (resolve lVal rVal) acc

                Nothing ->
                    Dict.insert key rVal acc
        )
        left
        right


{-| Highest lamport wins; ties broken by highest peerId string.
-}
resolveConflict : Entry -> Entry -> Entry
resolveConflict a b =
    if
        (a.lamport > b.lamport)
            || (a.lamport == b.lamport && a.peerId >= b.peerId)
    then
        a

    else
        b


mergeLwwMaps : LwwMap -> LwwMap -> LwwMap
mergeLwwMaps =
    dictUnionWith resolveConflict


maxVersionVector : VersionVector -> VersionVector -> VersionVector
maxVersionVector =
    dictUnionWith max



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
                    VNull ->
                        Nothing

                    v ->
                        Just v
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

        Just lwwMap ->
            Dict.toList lwwMap
                |> List.filterMap
                    (\( key, entry ) ->
                        case entry.value of
                            VNull ->
                                Nothing

                            v ->
                                Just ( key, v )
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

        Just lwwMap ->
            Dict.toList lwwMap
                |> List.filterMap
                    (\( key, entry ) ->
                        case entry.value of
                            VNull ->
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
            { value = value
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
    Doc
        { peerId = stateA.peerId
        , lamport = max stateA.lamport stateB.lamport
        , maps = dictUnionWith mergeLwwMaps stateA.maps stateB.maps
        , versionVector = maxVersionVector stateA.versionVector stateB.versionVector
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
    encodeDocState state


{-| Decode a document from a JSON snapshot.
-}
decodeSnapshot : Decoder Doc
decodeSnapshot =
    decodeDocState |> Decode.map Doc


{-| Encode only the entries that a remote peer has not yet seen,
based on the remote's version vector.

    delta =
        encodeDelta remoteVersion localDoc

-}
encodeDelta : Version -> Doc -> Encode.Value
encodeDelta (Version remoteVV) (Doc state) =
    let
        filterMap : LwwMap -> LwwMap
        filterMap lwwMap =
            Dict.filter
                (\_ entry ->
                    entry.lamport > (Dict.get entry.peerId remoteVV |> Maybe.withDefault 0)
                )
                lwwMap

        filteredMaps =
            Dict.map (\_ lwwMap -> filterMap lwwMap) state.maps
                |> Dict.filter (\_ lwwMap -> not (Dict.isEmpty lwwMap))
    in
    Encode.object
        [ ( "maps", encodeMaps filteredMaps )
        , ( "versionVector", encodeVersionVector state.versionVector )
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
                (Decode.field "maps" decodeMaps)
                (Decode.field "versionVector" decodeVersionVector)
                (Decode.field "lamport" Decode.int)
    in
    case Decode.decodeValue deltaDecoder deltaJson of
        Err err ->
            Err (Decode.errorToString err)

        Ok delta ->
            Ok
                (Doc
                    { peerId = state.peerId
                    , lamport = max state.lamport delta.lamport
                    , maps = dictUnionWith mergeLwwMaps state.maps delta.maps
                    , versionVector = maxVersionVector state.versionVector delta.versionVector
                    }
                )



-- JSON ENCODERS/DECODERS


encodeValue : Value -> Encode.Value
encodeValue value =
    case value of
        VString s ->
            Encode.object [ ( "type", Encode.string "string" ), ( "v", Encode.string s ) ]

        VInt i ->
            Encode.object [ ( "type", Encode.string "int" ), ( "v", Encode.int i ) ]

        VFloat f ->
            Encode.object [ ( "type", Encode.string "float" ), ( "v", Encode.float f ) ]

        VBool b ->
            Encode.object [ ( "type", Encode.string "bool" ), ( "v", Encode.bool b ) ]

        VNull ->
            Encode.object [ ( "type", Encode.string "null" ) ]

        VMap pairs ->
            Encode.object
                [ ( "type", Encode.string "map" )
                , ( "v", Encode.list encodePair pairs )
                ]


encodePair : ( String, Value ) -> Encode.Value
encodePair ( k, v ) =
    Encode.object [ ( "k", Encode.string k ), ( "v", encodeValue v ) ]


decodeValue : Decoder Value
decodeValue =
    Decode.field "type" Decode.string
        |> Decode.andThen
            (\t ->
                case t of
                    "string" ->
                        Decode.field "v" Decode.string |> Decode.map VString

                    "int" ->
                        Decode.field "v" Decode.int |> Decode.map VInt

                    "float" ->
                        Decode.field "v" Decode.float |> Decode.map VFloat

                    "bool" ->
                        Decode.field "v" Decode.bool |> Decode.map VBool

                    "null" ->
                        Decode.succeed VNull

                    "map" ->
                        Decode.field "v" (Decode.list decodePair) |> Decode.map VMap

                    _ ->
                        Decode.fail ("Unknown Value type: " ++ t)
            )


decodePair : Decoder ( String, Value )
decodePair =
    Decode.map2 Tuple.pair
        (Decode.field "k" Decode.string)
        (Decode.field "v" (Decode.lazy (\() -> decodeValue)))


encodeEntry : Entry -> Encode.Value
encodeEntry entry =
    Encode.object
        [ ( "value", encodeValue entry.value )
        , ( "lamport", Encode.int entry.lamport )
        , ( "peerId", Encode.string entry.peerId )
        ]


decodeEntry : Decoder Entry
decodeEntry =
    Decode.map3 Entry
        (Decode.field "value" decodeValue)
        (Decode.field "lamport" Decode.int)
        (Decode.field "peerId" Decode.string)


encodeLwwMap : LwwMap -> Encode.Value
encodeLwwMap lwwMap =
    Dict.toList lwwMap
        |> Encode.list
            (\( key, entry ) ->
                Encode.object
                    [ ( "key", Encode.string key )
                    , ( "entry", encodeEntry entry )
                    ]
            )


decodeLwwMap : Decoder LwwMap
decodeLwwMap =
    Decode.list
        (Decode.map2 Tuple.pair
            (Decode.field "key" Decode.string)
            (Decode.field "entry" decodeEntry)
        )
        |> Decode.map Dict.fromList


encodeMaps : Dict String LwwMap -> Encode.Value
encodeMaps maps =
    Dict.toList maps
        |> Encode.list
            (\( name, lwwMap ) ->
                Encode.object
                    [ ( "name", Encode.string name )
                    , ( "map", encodeLwwMap lwwMap )
                    ]
            )


decodeMaps : Decoder (Dict String LwwMap)
decodeMaps =
    Decode.list
        (Decode.map2 Tuple.pair
            (Decode.field "name" Decode.string)
            (Decode.field "map" decodeLwwMap)
        )
        |> Decode.map Dict.fromList


encodeVersionVector : VersionVector -> Encode.Value
encodeVersionVector vv =
    Dict.toList vv
        |> Encode.list
            (\( peer, clock ) ->
                Encode.object
                    [ ( "peer", Encode.string peer )
                    , ( "clock", Encode.int clock )
                    ]
            )


decodeVersionVector : Decoder VersionVector
decodeVersionVector =
    Decode.list
        (Decode.map2 Tuple.pair
            (Decode.field "peer" Decode.string)
            (Decode.field "clock" Decode.int)
        )
        |> Decode.map Dict.fromList


encodeDocState : DocState -> Encode.Value
encodeDocState doc =
    Encode.object
        [ ( "peerId", Encode.string doc.peerId )
        , ( "lamport", Encode.int doc.lamport )
        , ( "maps", encodeMaps doc.maps )
        , ( "versionVector", encodeVersionVector doc.versionVector )
        ]


decodeDocState : Decoder DocState
decodeDocState =
    Decode.map4 DocState
        (Decode.field "peerId" Decode.string)
        (Decode.field "lamport" Decode.int)
        (Decode.field "maps" decodeMaps)
        (Decode.field "versionVector" decodeVersionVector)
