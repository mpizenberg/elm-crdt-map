module Tests exposing (..)

import CrdtMap exposing (Doc, Value(..))
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Test exposing (..)



-- HELPERS


doc1 : Doc
doc1 =
    CrdtMap.empty "peer-1"


doc2 : Doc
doc2 =
    CrdtMap.empty "peer-2"



-- TESTS


suite : Test
suite =
    describe "Crdt"
        [ basicOps
        , nestedMaps
        , deleteTests
        , mergeTests
        , snapshotTests
        , deltaSyncTests
        , edgeCases
        ]


basicOps : Test
basicOps =
    describe "Basic operations"
        [ test "empty doc has no keys" <|
            \_ ->
                CrdtMap.keys "users" doc1
                    |> Expect.equal []
        , test "set and get a string" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.get "users" "alice"
                    |> Expect.equal (Just (VString "online"))
        , test "set and get an int" <|
            \_ ->
                doc1
                    |> CrdtMap.set "scores" "alice" (VInt 42)
                    |> CrdtMap.get "scores" "alice"
                    |> Expect.equal (Just (VInt 42))
        , test "set and get a float" <|
            \_ ->
                doc1
                    |> CrdtMap.set "metrics" "latency" (VFloat 3.14)
                    |> CrdtMap.get "metrics" "latency"
                    |> Expect.equal (Just (VFloat 3.14))
        , test "set and get a bool" <|
            \_ ->
                doc1
                    |> CrdtMap.set "flags" "active" (VBool True)
                    |> CrdtMap.get "flags" "active"
                    |> Expect.equal (Just (VBool True))
        , test "get missing key returns Nothing" <|
            \_ ->
                doc1
                    |> CrdtMap.get "users" "nobody"
                    |> Expect.equal Nothing
        , test "get from missing map returns Nothing" <|
            \_ ->
                doc1
                    |> CrdtMap.get "nonexistent" "key"
                    |> Expect.equal Nothing
        , test "keys lists all set keys" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.set "users" "bob" (VString "away")
                    |> CrdtMap.keys "users"
                    |> List.sort
                    |> Expect.equal [ "alice", "bob" ]
        , test "getAll returns all entries" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.set "users" "bob" (VString "away")
                    |> CrdtMap.getAll "users"
                    |> List.sortBy Tuple.first
                    |> Expect.equal [ ( "alice", VString "online" ), ( "bob", VString "away" ) ]
        , test "set overwrites previous value" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.set "users" "alice" (VString "away")
                    |> CrdtMap.get "users" "alice"
                    |> Expect.equal (Just (VString "away"))
        , test "multiple maps are independent" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")
                            |> CrdtMap.set "scores" "alice" (VInt 100)
                in
                ( CrdtMap.get "users" "alice" d, CrdtMap.get "scores" "alice" d )
                    |> Expect.equal ( Just (VString "online"), Just (VInt 100) )
        ]


nestedMaps : Test
nestedMaps =
    describe "Nested maps"
        [ test "setNested and getNested round-trip" <|
            \_ ->
                let
                    pairs =
                        [ ( "name", VString "Alice" ), ( "age", VInt 30 ) ]
                in
                doc1
                    |> CrdtMap.setNested "users" "alice" pairs
                    |> CrdtMap.getNested "users" "alice"
                    |> Expect.equal (Just pairs)
        , test "getNested returns Nothing for non-VMap value" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.getNested "users" "alice"
                    |> Expect.equal Nothing
        , test "getNested returns Nothing for missing key" <|
            \_ ->
                doc1
                    |> CrdtMap.getNested "users" "nobody"
                    |> Expect.equal Nothing
        , test "get returns VMap for nested value" <|
            \_ ->
                let
                    pairs =
                        [ ( "name", VString "Alice" ) ]
                in
                doc1
                    |> CrdtMap.setNested "users" "alice" pairs
                    |> CrdtMap.get "users" "alice"
                    |> Expect.equal (Just (VMap pairs))
        ]


deleteTests : Test
deleteTests =
    describe "Delete"
        [ test "delete makes get return Nothing" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.delete "users" "alice"
                    |> CrdtMap.get "users" "alice"
                    |> Expect.equal Nothing
        , test "delete removes key from keys list" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.set "users" "bob" (VString "away")
                    |> CrdtMap.delete "users" "alice"
                    |> CrdtMap.keys "users"
                    |> Expect.equal [ "bob" ]
        , test "delete removes entry from getAll" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.set "users" "bob" (VString "away")
                    |> CrdtMap.delete "users" "alice"
                    |> CrdtMap.getAll "users"
                    |> Expect.equal [ ( "bob", VString "away" ) ]
        , test "re-set after delete works" <|
            \_ ->
                doc1
                    |> CrdtMap.set "users" "alice" (VString "online")
                    |> CrdtMap.delete "users" "alice"
                    |> CrdtMap.set "users" "alice" (VString "back")
                    |> CrdtMap.get "users" "alice"
                    |> Expect.equal (Just (VString "back"))
        ]


mergeTests : Test
mergeTests =
    describe "Merge"
        [ test "merge combines entries from both docs" <|
            \_ ->
                let
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "online")

                    b =
                        doc2 |> CrdtMap.set "users" "bob" (VString "away")

                    merged =
                        CrdtMap.merge a b
                in
                ( CrdtMap.get "users" "alice" merged, CrdtMap.get "users" "bob" merged )
                    |> Expect.equal ( Just (VString "online"), Just (VString "away") )
        , test "merge resolves conflict by higher lamport" <|
            \_ ->
                let
                    -- peer-1 sets alice at lamport 1
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "from-peer-1")

                    -- peer-2 sets alice at lamport 1, then sets bob at lamport 2,
                    -- then sets alice again at lamport 3
                    b =
                        doc2
                            |> CrdtMap.set "users" "alice" (VString "old")
                            |> CrdtMap.set "users" "bob" (VString "x")
                            |> CrdtMap.set "users" "alice" (VString "from-peer-2")

                    merged =
                        CrdtMap.merge a b
                in
                CrdtMap.get "users" "alice" merged
                    |> Expect.equal (Just (VString "from-peer-2"))
        , test "merge breaks ties by peerId (higher wins)" <|
            \_ ->
                let
                    -- Both at lamport 1, peer-2 > peer-1 lexicographically
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "from-peer-1")

                    b =
                        doc2 |> CrdtMap.set "users" "alice" (VString "from-peer-2")

                    merged =
                        CrdtMap.merge a b
                in
                CrdtMap.get "users" "alice" merged
                    |> Expect.equal (Just (VString "from-peer-2"))
        , test "merge is commutative" <|
            \_ ->
                let
                    a =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "a")
                            |> CrdtMap.set "users" "charlie" (VString "c")

                    b =
                        doc2
                            |> CrdtMap.set "users" "alice" (VString "b")
                            |> CrdtMap.set "users" "bob" (VString "d")

                    ab =
                        CrdtMap.merge a b

                    ba =
                        CrdtMap.merge b a
                in
                CrdtMap.getAll "users" ab
                    |> List.sortBy Tuple.first
                    |> Expect.equal
                        (CrdtMap.getAll "users" ba |> List.sortBy Tuple.first)
        , test "merge is idempotent" <|
            \_ ->
                let
                    a =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")
                            |> CrdtMap.set "users" "bob" (VString "away")

                    merged =
                        CrdtMap.merge a a
                in
                CrdtMap.getAll "users" merged
                    |> List.sortBy Tuple.first
                    |> Expect.equal
                        (CrdtMap.getAll "users" a |> List.sortBy Tuple.first)
        , test "merge is associative" <|
            \_ ->
                let
                    a =
                        doc1 |> CrdtMap.set "data" "x" (VInt 1)

                    b =
                        doc2 |> CrdtMap.set "data" "x" (VInt 2)

                    c =
                        CrdtMap.empty "peer-3" |> CrdtMap.set "data" "x" (VInt 3)

                    ab_c =
                        CrdtMap.merge (CrdtMap.merge a b) c

                    a_bc =
                        CrdtMap.merge a (CrdtMap.merge b c)
                in
                CrdtMap.getAll "data" ab_c
                    |> Expect.equal (CrdtMap.getAll "data" a_bc)
        , test "merge preserves local peerId" <|
            \_ ->
                let
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "online")

                    b =
                        doc2 |> CrdtMap.set "users" "bob" (VString "away")

                    merged =
                        CrdtMap.merge a b

                    -- After merge, writing should use peer-1's identity
                    afterWrite =
                        merged |> CrdtMap.set "users" "charlie" (VString "new")
                in
                -- If peerId is preserved, the entry should resolve correctly
                CrdtMap.get "users" "charlie" afterWrite
                    |> Expect.equal (Just (VString "new"))
        , test "merge handles delete vs set correctly" <|
            \_ ->
                let
                    -- peer-1 sets then deletes (lamport 1, 2)
                    a =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")
                            |> CrdtMap.delete "users" "alice"

                    -- peer-2 only sets (lamport 1)
                    b =
                        doc2 |> CrdtMap.set "users" "alice" (VString "from-peer-2")

                    merged =
                        CrdtMap.merge a b
                in
                -- peer-1's delete at lamport 2 beats peer-2's set at lamport 1
                CrdtMap.get "users" "alice" merged
                    |> Expect.equal Nothing
        , test "merge combines different maps" <|
            \_ ->
                let
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "online")

                    b =
                        doc2 |> CrdtMap.set "scores" "alice" (VInt 100)

                    merged =
                        CrdtMap.merge a b
                in
                ( CrdtMap.get "users" "alice" merged, CrdtMap.get "scores" "alice" merged )
                    |> Expect.equal ( Just (VString "online"), Just (VInt 100) )
        ]


snapshotTests : Test
snapshotTests =
    describe "Snapshot encode/decode"
        [ test "empty doc round-trips" <|
            \_ ->
                let
                    encoded =
                        CrdtMap.encodeSnapshot doc1

                    decoded =
                        Decode.decodeValue CrdtMap.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        CrdtMap.keys "users" restored
                            |> Expect.equal []

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "doc with data round-trips" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")
                            |> CrdtMap.set "scores" "alice" (VInt 42)
                            |> CrdtMap.set "flags" "active" (VBool True)

                    encoded =
                        CrdtMap.encodeSnapshot d

                    decoded =
                        Decode.decodeValue CrdtMap.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        ( CrdtMap.get "users" "alice" restored
                        , CrdtMap.get "scores" "alice" restored
                        , CrdtMap.get "flags" "active" restored
                        )
                            |> Expect.equal
                                ( Just (VString "online")
                                , Just (VInt 42)
                                , Just (VBool True)
                                )

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "nested map round-trips through snapshot" <|
            \_ ->
                let
                    pairs =
                        [ ( "name", VString "Alice" ), ( "age", VInt 30 ) ]

                    d =
                        doc1 |> CrdtMap.setNested "users" "alice" pairs

                    encoded =
                        CrdtMap.encodeSnapshot d

                    decoded =
                        Decode.decodeValue CrdtMap.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        CrdtMap.getNested "users" "alice" restored
                            |> Expect.equal (Just pairs)

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "withPeerId works after snapshot restore" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")

                    encoded =
                        CrdtMap.encodeSnapshot d

                    decoded =
                        Decode.decodeValue CrdtMap.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        let
                            newDoc =
                                restored
                                    |> CrdtMap.withPeerId "new-peer"
                                    |> CrdtMap.set "users" "bob" (VString "hi")
                        in
                        CrdtMap.get "users" "bob" newDoc
                            |> Expect.equal (Just (VString "hi"))

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "float preserved across snapshot (not confused with int)" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "m" "pi" (VFloat 3.14)
                            |> CrdtMap.set "m" "count" (VInt 3)

                    encoded =
                        CrdtMap.encodeSnapshot d

                    decoded =
                        Decode.decodeValue CrdtMap.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        ( CrdtMap.get "m" "pi" restored
                        , CrdtMap.get "m" "count" restored
                        )
                            |> Expect.equal
                                ( Just (VFloat 3.14)
                                , Just (VInt 3)
                                )

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        ]


deltaSyncTests : Test
deltaSyncTests =
    describe "Delta sync"
        [ test "delta from empty version contains all entries" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "users" "alice" (VString "online")
                            |> CrdtMap.set "users" "bob" (VString "away")

                    remoteVersion =
                        CrdtMap.version doc2

                    delta =
                        CrdtMap.encodeDelta remoteVersion d
                in
                case CrdtMap.applyDelta delta doc2 of
                    Ok updated ->
                        CrdtMap.getAll "users" updated
                            |> List.sortBy Tuple.first
                            |> Expect.equal
                                [ ( "alice", VString "online" )
                                , ( "bob", VString "away" )
                                ]

                    Err err ->
                        Expect.fail err
        , test "delta excludes entries remote already has" <|
            \_ ->
                let
                    -- Both peers write something
                    a =
                        doc1 |> CrdtMap.set "users" "alice" (VString "online")

                    b =
                        doc2 |> CrdtMap.set "users" "bob" (VString "away")

                    -- Merge so they have the same state
                    mergedA =
                        CrdtMap.merge a b

                    mergedB =
                        CrdtMap.merge b a

                    -- peer-1 writes something new
                    updatedA =
                        mergedA |> CrdtMap.set "users" "charlie" (VString "new")

                    -- Send delta from updatedA to mergedB
                    remoteVersion =
                        CrdtMap.version mergedB

                    delta =
                        CrdtMap.encodeDelta remoteVersion updatedA
                in
                case CrdtMap.applyDelta delta mergedB of
                    Ok updated ->
                        CrdtMap.getAll "users" updated
                            |> List.sortBy Tuple.first
                            |> Expect.equal
                                [ ( "alice", VString "online" )
                                , ( "bob", VString "away" )
                                , ( "charlie", VString "new" )
                                ]

                    Err err ->
                        Expect.fail err
        , test "bidirectional delta sync" <|
            \_ ->
                let
                    -- Both start empty, then diverge
                    a0 =
                        doc1 |> CrdtMap.set "data" "x" (VString "from-a")

                    b0 =
                        doc2 |> CrdtMap.set "data" "y" (VString "from-b")

                    -- Exchange deltas
                    deltaAtoB =
                        CrdtMap.encodeDelta (CrdtMap.version b0) a0

                    deltaBtoA =
                        CrdtMap.encodeDelta (CrdtMap.version a0) b0
                in
                case ( CrdtMap.applyDelta deltaBtoA a0, CrdtMap.applyDelta deltaAtoB b0 ) of
                    ( Ok a1, Ok b1 ) ->
                        ( CrdtMap.getAll "data" a1 |> List.sortBy Tuple.first
                        , CrdtMap.getAll "data" b1 |> List.sortBy Tuple.first
                        )
                            |> Expect.equal
                                ( [ ( "x", VString "from-a" ), ( "y", VString "from-b" ) ]
                                , [ ( "x", VString "from-a" ), ( "y", VString "from-b" ) ]
                                )

                    ( Err err, _ ) ->
                        Expect.fail ("applyDelta to A failed: " ++ err)

                    ( _, Err err ) ->
                        Expect.fail ("applyDelta to B failed: " ++ err)
        , test "delta with conflicting keys resolves correctly" <|
            \_ ->
                let
                    -- peer-1 sets x, peer-2 sets x with higher lamport
                    a =
                        doc1 |> CrdtMap.set "data" "x" (VString "from-a")

                    b =
                        doc2
                            |> CrdtMap.set "data" "dummy" (VString "bump")
                            |> CrdtMap.set "data" "x" (VString "from-b")

                    delta =
                        CrdtMap.encodeDelta (CrdtMap.version a) b
                in
                case CrdtMap.applyDelta delta a of
                    Ok updated ->
                        -- peer-2's entry at lamport 2 beats peer-1's at lamport 1
                        CrdtMap.get "data" "x" updated
                            |> Expect.equal (Just (VString "from-b"))

                    Err err ->
                        Expect.fail err
        , test "applyDelta with invalid JSON returns Err" <|
            \_ ->
                let
                    badJson =
                        Encode.string "not a delta"
                in
                case CrdtMap.applyDelta badJson doc1 of
                    Ok _ ->
                        Expect.fail "Expected Err but got Ok"

                    Err _ ->
                        Expect.pass
        ]


edgeCases : Test
edgeCases =
    describe "Edge cases"
        [ test "empty merge is identity" <|
            \_ ->
                let
                    merged =
                        CrdtMap.merge doc1 doc2
                in
                CrdtMap.keys "anything" merged
                    |> Expect.equal []
        , test "set VNull directly acts as delete" <|
            \_ ->
                doc1
                    |> CrdtMap.set "m" "k" (VString "hi")
                    |> CrdtMap.set "m" "k" VNull
                    |> CrdtMap.get "m" "k"
                    |> Expect.equal Nothing
        , test "getAll on empty map returns empty list" <|
            \_ ->
                CrdtMap.getAll "nonexistent" doc1
                    |> Expect.equal []
        , test "keys on empty map returns empty list" <|
            \_ ->
                CrdtMap.keys "nonexistent" doc1
                    |> Expect.equal []
        , test "many writes increment lamport correctly" <|
            \_ ->
                let
                    d =
                        doc1
                            |> CrdtMap.set "m" "a" (VInt 1)
                            |> CrdtMap.set "m" "b" (VInt 2)
                            |> CrdtMap.set "m" "c" (VInt 3)
                            |> CrdtMap.set "m" "a" (VInt 4)

                    -- After 4 writes, a later write should still win over earlier
                    -- If we merge with a doc that wrote at lamport 1, our lamport 4 wins
                    other =
                        doc2 |> CrdtMap.set "m" "a" (VInt 99)

                    merged =
                        CrdtMap.merge d other
                in
                CrdtMap.get "m" "a" merged
                    |> Expect.equal (Just (VInt 4))
        ]
