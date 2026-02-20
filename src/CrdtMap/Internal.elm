module CrdtMap.Internal exposing (..)

import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode



-- TYPES


type alias Entry =
    { value : Value
    , lamport : Int
    , peerId : String
    }


type Value
    = VString String
    | VInt Int
    | VFloat Float
    | VBool Bool
    | VNull
    | VMap (List ( String, Value ))


type alias CrdtMap =
    Dict String Entry


type alias VersionVector =
    Dict String Int


type alias DocState =
    { peerId : String
    , lamport : Int
    , maps : Dict String CrdtMap
    , versionVector : VersionVector
    }



-- HELPERS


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


{-| Returns True if a beats b (a should be kept).
Highest lamport wins; ties broken by highest peerId string.
-}
entryBeats : Entry -> Entry -> Bool
entryBeats a b =
    (a.lamport > b.lamport)
        || (a.lamport == b.lamport && a.peerId >= b.peerId)


resolveConflict : Entry -> Entry -> Entry
resolveConflict a b =
    if entryBeats a b then
        a

    else
        b


mergeCrdtMaps : CrdtMap -> CrdtMap -> CrdtMap
mergeCrdtMaps =
    dictUnionWith resolveConflict


maxVersionVector : VersionVector -> VersionVector -> VersionVector
maxVersionVector =
    dictUnionWith max



-- VALUE ENCODERS/DECODERS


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



-- ENTRY ENCODERS/DECODERS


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



-- CRDT MAP ENCODERS/DECODERS


encodeCrdtMap : CrdtMap -> Encode.Value
encodeCrdtMap crdtMap =
    Dict.toList crdtMap
        |> Encode.list
            (\( key, entry ) ->
                Encode.object
                    [ ( "key", Encode.string key )
                    , ( "entry", encodeEntry entry )
                    ]
            )


decodeCrdtMap : Decoder CrdtMap
decodeCrdtMap =
    Decode.list
        (Decode.map2 Tuple.pair
            (Decode.field "key" Decode.string)
            (Decode.field "entry" decodeEntry)
        )
        |> Decode.map Dict.fromList



-- VERSION VECTOR ENCODERS/DECODERS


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



-- DOC STATE ENCODERS/DECODERS


encodeMaps : Dict String CrdtMap -> Encode.Value
encodeMaps maps =
    Dict.toList maps
        |> Encode.list
            (\( name, crdtMap ) ->
                Encode.object
                    [ ( "name", Encode.string name )
                    , ( "map", encodeCrdtMap crdtMap )
                    ]
            )


decodeMaps : Decoder (Dict String CrdtMap)
decodeMaps =
    Decode.list
        (Decode.map2 Tuple.pair
            (Decode.field "name" Decode.string)
            (Decode.field "map" decodeCrdtMap)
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
