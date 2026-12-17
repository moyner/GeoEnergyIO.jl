using GeoEnergyIO, Test

@testset "Group control keyword records" begin
    for (units, liquid, gas) in (("METRIC", 1.0, 1.0),
            ("FIELD", 0.158987294928, 1000*0.3048^3))
        deck = """
RUNSPEC
$units
SCHEDULE
WELSPECS
P1 G 1 1 1000 OIL /
P2 G 2 1 1000 OIL /
/
GCONPROD
G LRAT 100 200 300 400 RATE 9* /
/
GECON
G 100 200 0.75 50 0.002 WELL NO 3 /
FIELD 4* 1.0E-6 WELL /
/
GECON
SUB 1* 200000 /
/
GCONINJE
G GAS RATE 100 200 0.5 0.8 /
G WATER RATE 200 /
G GAS FLD 4* YES 123 RATE /
G WATER FLD 4* YES 456 RATE /
/
WGRUPCON
'P*' NO /
P1 YES 10 OIL 0.5 /
/
TSTEP
1 /
GCONPROD
G ORAT 50 /
/
WELTARG
P1 RESV 125 /
P1 VFP 3 /
P1 LIFT 350 /
/
GEFAC
G 0.5 NO /
/
GCONSALE
G 300 400 100 RATE /
/
GCONSUMP
G 20 10 /
F -0.15 /
/
CSKIN
'P*' 4* 5 /
/
GUIDERAT
2 OIL 1 1 1 1 1 1 /
GCONPROD
G ORAT 50 10 2* RATE 3* NONE /
/
TSTEP
1 /
END
"""
        mktempdir() do dir
            path = joinpath(dir, "GROUPS.DATA")
            write(path, deck)
            steps = parse_data_file(path; silent = true)["SCHEDULE"]["STEPS"]
            rec = only(steps[1]["GCONPROD"])
            @test length(rec) == 21
            @test rec[3:6] ≈ [100liquid, 200liquid, 300gas, 400liquid]./86400
            @test rec[7:8] == ["RATE", "YES"]
            @test rec[11:13] == ["", "", ""]
            @test isnan(rec[9])
            @test isinf(rec[14])
            economic = steps[1]["GECON"]
            @test length(economic) == 3
            @test economic[1][2:6] ≈ [100liquid/86400, 200gas/86400, 0.75, 50gas/liquid, 0.002liquid/gas]
            @test economic[1][7:9] == ["WELL", "NO", 3]
            @test economic[2][2:6] ≈ [0, 0, 0, 0, 1e-6*liquid/gas]
            @test economic[3][2:6] ≈ [0, 200000gas/86400, 0, 0, 0]
            @test economic[3][7:9] == ["NONE", "NO", 0]
            inj = steps[1]["GCONINJE"]
            @test inj[1][4:7] ≈ [100gas/86400, 200liquid/86400, 0.5, 0.8]
            @test inj[2][4] ≈ 200liquid/86400
            @test isinf(inj[2][5])
            @test isnan(inj[2][6])
            @test inj[2][8:10] == ["YES", 0.0, ""]
            @test inj[3][9] == 123
            @test inj[4][9] == 456
            guide = steps[1]["WGRUPCON"]
            @test Set(first.(guide[1:2])) == Set(["P1", "P2"])
            @test all(rec -> rec[2:5] == ["NO", -1.0, "", 1.0], guide[1:2])
            @test guide[3][3] ≈ 10liquid/86400
            @test guide[3][5] == 0.5
            @test first(steps[2]["GCONPROD"])[3] ≈ 50liquid/86400
            @test last(steps[2]["GCONPROD"])[11] == "NONE"
            @test only(steps[2]["GEFAC"]) == ["G", 0.5, "NO"]
            @test last.(steps[2]["WELTARG"]) ≈ [125liquid/86400, 3, 350]
            @test only(steps[2]["GCONSALE"])[2:4] ≈ [300, 400, 100].*gas./86400
            @test steps[2]["GCONSUMP"][1][2:3] ≈ [20, 10].*gas./86400
            @test steps[2]["GCONSUMP"][2][2] == -0.15
            @test Set(first.(steps[2]["CSKIN"])) == Set(["P1", "P2"])
            @test all(rec -> rec[2:6] == [0, 0, 0, 0, 5.0], steps[2]["CSKIN"])
            @test steps[2]["GUIDERAT"][1:2] == [2*86400.0, "OIL"]
        end
    end
end

@testset "ACTIONX blocks stay conditional" begin
    mktempdir() do dir
        path = joinpath(dir, "ACTION.DATA")
        function parse_block(block)
            write(path, """
            RUNSPEC
            FIELD
            SCHEDULE
            WELSPECS
            P1 G 1 1 1000 OIL /
            /
            $block
            TSTEP
            1 /
            END
            """)
            return first(parse_data_file(path; silent = true)["SCHEDULE"]["STEPS"])
        end
        step = parse_block("""
        UDQ
        ASSIGN FU_MAX 500 /
        DEFINE WU_INV 1/(WWCT 'P*') /
        /
        ACTIONX
        'REDUCE' 3 0.25 /
        WOPR 'P*' > FU_MAX AND /
        YEAR >= 2020 /
        /
        WELTARG
        '?' ORAT 125 / -- keep conditional
        /
        ENDACTIO
        ACTIONX
        CLOSE /
        DAY = 1 /
        /
        WELOPEN
        P1 SHUT /
        /
        ENDACTIO
        """)
        @test !haskey(step, "WELOPEN") && !haskey(step, "WELTARG")
        @test step["UDQ"] == ["ASSIGN FU_MAX 500", "DEFINE WU_INV 1/(WWCT 'P*')"]
        a, b = step["ACTIONX"]
        @test (a.name, a.count, a.wait) == ("REDUCE", 3, 21600.0)
        @test (b.count, b.wait) == (1, 0.0)
        @test a.conditions == ["WOPR 'P*' > FU_MAX AND", "YEAR >= 2020"]
        @test a.body == ["WELTARG", "'?' ORAT 125 /", "/"]
        @test_throws ArgumentError parse_block("ACTIONX\n A /\n DAY > 1 /\n/\nWELOPEN\nP1 SHUT /\n/")
        @test_throws ArgumentError parse_block("ENDACTIO")
        extra = parse_block("WELPI\nP1 2 /\n/\nNEXT\n0.5 /")
        @test extra["NEXTSTEP"] == [43200.0, "NO"]
        @test only(extra["WELPI"])[2] ≈ 2*0.158987294928/86400/6894.757293168 rtol = 1e-5
    end
end

@testset "ACTIONX numeric arguments preserve literal names" begin
    data = Dict("RUNSPEC" => Dict("METRIC" => true))
    function resolve(target, variable)
        @test target == "FUEL"
        @test variable == "GU_RATE"
        return 43200.0
    end
    step = GeoEnergyIO.InputParser.parse_action_records(data, "GCONINJE",
        ["'FUEL', GAS, RATE, 'GU_RATE', 6*, 'GULF'"]; resolve)
    record = only(step["GCONINJE"])
    @test record[1] == "FUEL"
    @test record[4] ≈ 0.5
    @test record[11] == "GULF"
end
