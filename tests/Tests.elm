module Tests exposing (..)

import Crdt exposing (Doc, Value(..))
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Test exposing (..)



-- HELPERS


doc1 : Doc
doc1 =
    Crdt.empty "peer-1"


doc2 : Doc
doc2 =
    Crdt.empty "peer-2"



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
                Crdt.keys "users" doc1
                    |> Expect.equal []
        , test "set and get a string" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.get "users" "alice"
                    |> Expect.equal (Just (VString "online"))
        , test "set and get an int" <|
            \_ ->
                doc1
                    |> Crdt.set "scores" "alice" (VInt 42)
                    |> Crdt.get "scores" "alice"
                    |> Expect.equal (Just (VInt 42))
        , test "set and get a float" <|
            \_ ->
                doc1
                    |> Crdt.set "metrics" "latency" (VFloat 3.14)
                    |> Crdt.get "metrics" "latency"
                    |> Expect.equal (Just (VFloat 3.14))
        , test "set and get a bool" <|
            \_ ->
                doc1
                    |> Crdt.set "flags" "active" (VBool True)
                    |> Crdt.get "flags" "active"
                    |> Expect.equal (Just (VBool True))
        , test "get missing key returns Nothing" <|
            \_ ->
                doc1
                    |> Crdt.get "users" "nobody"
                    |> Expect.equal Nothing
        , test "get from missing map returns Nothing" <|
            \_ ->
                doc1
                    |> Crdt.get "nonexistent" "key"
                    |> Expect.equal Nothing
        , test "keys lists all set keys" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.set "users" "bob" (VString "away")
                    |> Crdt.keys "users"
                    |> List.sort
                    |> Expect.equal [ "alice", "bob" ]
        , test "getAll returns all entries" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.set "users" "bob" (VString "away")
                    |> Crdt.getAll "users"
                    |> List.sortBy Tuple.first
                    |> Expect.equal [ ( "alice", VString "online" ), ( "bob", VString "away" ) ]
        , test "set overwrites previous value" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.set "users" "alice" (VString "away")
                    |> Crdt.get "users" "alice"
                    |> Expect.equal (Just (VString "away"))
        , test "multiple maps are independent" <|
            \_ ->
                let
                    d =
                        doc1
                            |> Crdt.set "users" "alice" (VString "online")
                            |> Crdt.set "scores" "alice" (VInt 100)
                in
                ( Crdt.get "users" "alice" d, Crdt.get "scores" "alice" d )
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
                    |> Crdt.setNested "users" "alice" pairs
                    |> Crdt.getNested "users" "alice"
                    |> Expect.equal (Just pairs)
        , test "getNested returns Nothing for non-VMap value" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.getNested "users" "alice"
                    |> Expect.equal Nothing
        , test "getNested returns Nothing for missing key" <|
            \_ ->
                doc1
                    |> Crdt.getNested "users" "nobody"
                    |> Expect.equal Nothing
        , test "get returns VMap for nested value" <|
            \_ ->
                let
                    pairs =
                        [ ( "name", VString "Alice" ) ]
                in
                doc1
                    |> Crdt.setNested "users" "alice" pairs
                    |> Crdt.get "users" "alice"
                    |> Expect.equal (Just (VMap pairs))
        ]


deleteTests : Test
deleteTests =
    describe "Delete"
        [ test "delete makes get return Nothing" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.delete "users" "alice"
                    |> Crdt.get "users" "alice"
                    |> Expect.equal Nothing
        , test "delete removes key from keys list" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.set "users" "bob" (VString "away")
                    |> Crdt.delete "users" "alice"
                    |> Crdt.keys "users"
                    |> Expect.equal [ "bob" ]
        , test "delete removes entry from getAll" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.set "users" "bob" (VString "away")
                    |> Crdt.delete "users" "alice"
                    |> Crdt.getAll "users"
                    |> Expect.equal [ ( "bob", VString "away" ) ]
        , test "re-set after delete works" <|
            \_ ->
                doc1
                    |> Crdt.set "users" "alice" (VString "online")
                    |> Crdt.delete "users" "alice"
                    |> Crdt.set "users" "alice" (VString "back")
                    |> Crdt.get "users" "alice"
                    |> Expect.equal (Just (VString "back"))
        ]


mergeTests : Test
mergeTests =
    describe "Merge"
        [ test "merge combines entries from both docs" <|
            \_ ->
                let
                    a =
                        doc1 |> Crdt.set "users" "alice" (VString "online")

                    b =
                        doc2 |> Crdt.set "users" "bob" (VString "away")

                    merged =
                        Crdt.merge a b
                in
                ( Crdt.get "users" "alice" merged, Crdt.get "users" "bob" merged )
                    |> Expect.equal ( Just (VString "online"), Just (VString "away") )
        , test "merge resolves conflict by higher lamport" <|
            \_ ->
                let
                    -- peer-1 sets alice at lamport 1
                    a =
                        doc1 |> Crdt.set "users" "alice" (VString "from-peer-1")

                    -- peer-2 sets alice at lamport 1, then sets bob at lamport 2,
                    -- then sets alice again at lamport 3
                    b =
                        doc2
                            |> Crdt.set "users" "alice" (VString "old")
                            |> Crdt.set "users" "bob" (VString "x")
                            |> Crdt.set "users" "alice" (VString "from-peer-2")

                    merged =
                        Crdt.merge a b
                in
                Crdt.get "users" "alice" merged
                    |> Expect.equal (Just (VString "from-peer-2"))
        , test "merge breaks ties by peerId (higher wins)" <|
            \_ ->
                let
                    -- Both at lamport 1, peer-2 > peer-1 lexicographically
                    a =
                        doc1 |> Crdt.set "users" "alice" (VString "from-peer-1")

                    b =
                        doc2 |> Crdt.set "users" "alice" (VString "from-peer-2")

                    merged =
                        Crdt.merge a b
                in
                Crdt.get "users" "alice" merged
                    |> Expect.equal (Just (VString "from-peer-2"))
        , test "merge is commutative" <|
            \_ ->
                let
                    a =
                        doc1
                            |> Crdt.set "users" "alice" (VString "a")
                            |> Crdt.set "users" "charlie" (VString "c")

                    b =
                        doc2
                            |> Crdt.set "users" "alice" (VString "b")
                            |> Crdt.set "users" "bob" (VString "d")

                    ab =
                        Crdt.merge a b

                    ba =
                        Crdt.merge b a
                in
                Crdt.getAll "users" ab
                    |> List.sortBy Tuple.first
                    |> Expect.equal
                        (Crdt.getAll "users" ba |> List.sortBy Tuple.first)
        , test "merge is idempotent" <|
            \_ ->
                let
                    a =
                        doc1
                            |> Crdt.set "users" "alice" (VString "online")
                            |> Crdt.set "users" "bob" (VString "away")

                    merged =
                        Crdt.merge a a
                in
                Crdt.getAll "users" merged
                    |> List.sortBy Tuple.first
                    |> Expect.equal
                        (Crdt.getAll "users" a |> List.sortBy Tuple.first)
        , test "merge is associative" <|
            \_ ->
                let
                    a =
                        doc1 |> Crdt.set "data" "x" (VInt 1)

                    b =
                        doc2 |> Crdt.set "data" "x" (VInt 2)

                    c =
                        Crdt.empty "peer-3" |> Crdt.set "data" "x" (VInt 3)

                    ab_c =
                        Crdt.merge (Crdt.merge a b) c

                    a_bc =
                        Crdt.merge a (Crdt.merge b c)
                in
                Crdt.getAll "data" ab_c
                    |> Expect.equal (Crdt.getAll "data" a_bc)
        , test "merge preserves local peerId" <|
            \_ ->
                let
                    a =
                        doc1 |> Crdt.set "users" "alice" (VString "online")

                    b =
                        doc2 |> Crdt.set "users" "bob" (VString "away")

                    merged =
                        Crdt.merge a b

                    -- After merge, writing should use peer-1's identity
                    afterWrite =
                        merged |> Crdt.set "users" "charlie" (VString "new")
                in
                -- If peerId is preserved, the entry should resolve correctly
                Crdt.get "users" "charlie" afterWrite
                    |> Expect.equal (Just (VString "new"))
        , test "merge handles delete vs set correctly" <|
            \_ ->
                let
                    -- peer-1 sets then deletes (lamport 1, 2)
                    a =
                        doc1
                            |> Crdt.set "users" "alice" (VString "online")
                            |> Crdt.delete "users" "alice"

                    -- peer-2 only sets (lamport 1)
                    b =
                        doc2 |> Crdt.set "users" "alice" (VString "from-peer-2")

                    merged =
                        Crdt.merge a b
                in
                -- peer-1's delete at lamport 2 beats peer-2's set at lamport 1
                Crdt.get "users" "alice" merged
                    |> Expect.equal Nothing
        , test "merge combines different maps" <|
            \_ ->
                let
                    a =
                        doc1 |> Crdt.set "users" "alice" (VString "online")

                    b =
                        doc2 |> Crdt.set "scores" "alice" (VInt 100)

                    merged =
                        Crdt.merge a b
                in
                ( Crdt.get "users" "alice" merged, Crdt.get "scores" "alice" merged )
                    |> Expect.equal ( Just (VString "online"), Just (VInt 100) )
        ]


snapshotTests : Test
snapshotTests =
    describe "Snapshot encode/decode"
        [ test "empty doc round-trips" <|
            \_ ->
                let
                    encoded =
                        Crdt.encodeSnapshot doc1

                    decoded =
                        Decode.decodeValue Crdt.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        Crdt.keys "users" restored
                            |> Expect.equal []

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "doc with data round-trips" <|
            \_ ->
                let
                    d =
                        doc1
                            |> Crdt.set "users" "alice" (VString "online")
                            |> Crdt.set "scores" "alice" (VInt 42)
                            |> Crdt.set "flags" "active" (VBool True)

                    encoded =
                        Crdt.encodeSnapshot d

                    decoded =
                        Decode.decodeValue Crdt.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        ( Crdt.get "users" "alice" restored
                        , Crdt.get "scores" "alice" restored
                        , Crdt.get "flags" "active" restored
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
                        doc1 |> Crdt.setNested "users" "alice" pairs

                    encoded =
                        Crdt.encodeSnapshot d

                    decoded =
                        Decode.decodeValue Crdt.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        Crdt.getNested "users" "alice" restored
                            |> Expect.equal (Just pairs)

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "withPeerId works after snapshot restore" <|
            \_ ->
                let
                    d =
                        doc1
                            |> Crdt.set "users" "alice" (VString "online")

                    encoded =
                        Crdt.encodeSnapshot d

                    decoded =
                        Decode.decodeValue Crdt.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        let
                            newDoc =
                                restored
                                    |> Crdt.withPeerId "new-peer"
                                    |> Crdt.set "users" "bob" (VString "hi")
                        in
                        Crdt.get "users" "bob" newDoc
                            |> Expect.equal (Just (VString "hi"))

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "float preserved across snapshot (not confused with int)" <|
            \_ ->
                let
                    d =
                        doc1
                            |> Crdt.set "m" "pi" (VFloat 3.14)
                            |> Crdt.set "m" "count" (VInt 3)

                    encoded =
                        Crdt.encodeSnapshot d

                    decoded =
                        Decode.decodeValue Crdt.decodeSnapshot encoded
                in
                case decoded of
                    Ok restored ->
                        ( Crdt.get "m" "pi" restored
                        , Crdt.get "m" "count" restored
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
                            |> Crdt.set "users" "alice" (VString "online")
                            |> Crdt.set "users" "bob" (VString "away")

                    remoteVersion =
                        Crdt.version doc2

                    delta =
                        Crdt.encodeDelta remoteVersion d
                in
                case Crdt.applyDelta delta doc2 of
                    Ok updated ->
                        Crdt.getAll "users" updated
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
                        doc1 |> Crdt.set "users" "alice" (VString "online")

                    b =
                        doc2 |> Crdt.set "users" "bob" (VString "away")

                    -- Merge so they have the same state
                    mergedA =
                        Crdt.merge a b

                    mergedB =
                        Crdt.merge b a

                    -- peer-1 writes something new
                    updatedA =
                        mergedA |> Crdt.set "users" "charlie" (VString "new")

                    -- Send delta from updatedA to mergedB
                    remoteVersion =
                        Crdt.version mergedB

                    delta =
                        Crdt.encodeDelta remoteVersion updatedA
                in
                case Crdt.applyDelta delta mergedB of
                    Ok updated ->
                        Crdt.getAll "users" updated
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
                        doc1 |> Crdt.set "data" "x" (VString "from-a")

                    b0 =
                        doc2 |> Crdt.set "data" "y" (VString "from-b")

                    -- Exchange deltas
                    deltaAtoB =
                        Crdt.encodeDelta (Crdt.version b0) a0

                    deltaBtoA =
                        Crdt.encodeDelta (Crdt.version a0) b0
                in
                case ( Crdt.applyDelta deltaBtoA a0, Crdt.applyDelta deltaAtoB b0 ) of
                    ( Ok a1, Ok b1 ) ->
                        ( Crdt.getAll "data" a1 |> List.sortBy Tuple.first
                        , Crdt.getAll "data" b1 |> List.sortBy Tuple.first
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
                        doc1 |> Crdt.set "data" "x" (VString "from-a")

                    b =
                        doc2
                            |> Crdt.set "data" "dummy" (VString "bump")
                            |> Crdt.set "data" "x" (VString "from-b")

                    delta =
                        Crdt.encodeDelta (Crdt.version a) b
                in
                case Crdt.applyDelta delta a of
                    Ok updated ->
                        -- peer-2's entry at lamport 2 beats peer-1's at lamport 1
                        Crdt.get "data" "x" updated
                            |> Expect.equal (Just (VString "from-b"))

                    Err err ->
                        Expect.fail err
        , test "applyDelta with invalid JSON returns Err" <|
            \_ ->
                let
                    badJson =
                        Encode.string "not a delta"
                in
                case Crdt.applyDelta badJson doc1 of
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
                        Crdt.merge doc1 doc2
                in
                Crdt.keys "anything" merged
                    |> Expect.equal []
        , test "set VNull directly acts as delete" <|
            \_ ->
                doc1
                    |> Crdt.set "m" "k" (VString "hi")
                    |> Crdt.set "m" "k" VNull
                    |> Crdt.get "m" "k"
                    |> Expect.equal Nothing
        , test "getAll on empty map returns empty list" <|
            \_ ->
                Crdt.getAll "nonexistent" doc1
                    |> Expect.equal []
        , test "keys on empty map returns empty list" <|
            \_ ->
                Crdt.keys "nonexistent" doc1
                    |> Expect.equal []
        , test "many writes increment lamport correctly" <|
            \_ ->
                let
                    d =
                        doc1
                            |> Crdt.set "m" "a" (VInt 1)
                            |> Crdt.set "m" "b" (VInt 2)
                            |> Crdt.set "m" "c" (VInt 3)
                            |> Crdt.set "m" "a" (VInt 4)

                    -- After 4 writes, a later write should still win over earlier
                    -- If we merge with a doc that wrote at lamport 1, our lamport 4 wins
                    other =
                        doc2 |> Crdt.set "m" "a" (VInt 99)

                    merged =
                        Crdt.merge d other
                in
                Crdt.get "m" "a" merged
                    |> Expect.equal (Just (VInt 4))
        ]
