using GeoEnergyIO, Test

@testset "Vertical flow performance keywords" begin
    function parse_vfp_deck(text)
        mktempdir() do dir
            path = joinpath(dir, "VFP.DATA")
            write(path, text)
            return parse_data_file(path; silent = true)
        end
    end

    deck = """
RUNSPEC
FIELD
NETWORK
3 2 /
PROPS
VFPINJ
2 1000 GAS /
100 200 /
1000 2000 /
2 3000 4000 /
1 2*2000 /
VFPPROD
2 1200 LIQ WGR OGR THP IGLR FIELD /
100 200 /
1500 /
0.1 0.2 /
0.01 /
10 /
1 2 1 1 2300 2400 /
1 1 1 1 2100 2200 /
VFPPROD
3 1200 OIL WCT GLR THP '   ' FIELD BHP /
100 /
1500 /
0 /
0 /
0 /
1 1 1 1 2100 /
SOLUTION
PDVD
1200 2010
1300 2020 /
SCHEDULE
BRANPROP
G MID 2 15 /
MID TOP 9999 /
/
NODEPROP
G 1* /
MID 1* NO NO /
TOP 1000 /
/
WELSPECS
P G 1 1 1000 OIL /
/
WCONPROD
P OPEN THP 5* 1000 1500 2 10 /
/
WVFPDP
P -50 0.75 /
/
TSTEP
1 /
VFPINJ
2 250 WAT THP METRIC /
10 /
20 /
1 30 /
END
"""
    data = parse_vfp_deck(deck)
    psi = GeoEnergyIO.convert_between_unit_systems(1.0, :pressure; from = :field)
    gas = 1000*0.3048^3
    liquid = 0.158987294928
    @test data["RUNSPEC"]["NETWORK"] == [3, 2, 20]
    step = first(data["SCHEDULE"]["STEPS"])
    @test step["BRANPROP"][1] == Any["G", "MID", 2, 15.0, "NONE"]
    @test step["BRANPROP"][2][4] == 0.0
    @test isnan(step["NODEPROP"][1][2])
    @test step["NODEPROP"][3][2] ≈ 1000*6894.757 rtol = 1e-6
    @test_throws ArgumentError parse_vfp_deck(replace(deck, "G MID 2" => "G G 2"))
    injection = data["PROPS"]["VFPINJ"][2]
    @test injection.rate_type == :GAS
    @test injection.datum_depth ≈ 304.8
    @test injection.flow ≈ gas.*[100, 200]./86400
    @test injection.thp ≈ psi.*[1000, 2000]
    @test injection.values ≈ psi.*[2000 3000; 2000 4000]

    production = data["PROPS"]["VFPPROD"][2]
    @test production.flow ≈ liquid.*[100, 200]./86400
    @test production.wfr ≈ (liquid/gas).*[0.1, 0.2]
    @test production.gfr ≈ [liquid/gas*0.01]
    @test production.alq ≈ [gas/liquid*10]
    @test production.alq_scale ≈ gas/liquid
    @test size(production.values) == (2, 1, 2, 1, 1)
    @test production.values[:, 1, 2, 1, 1] ≈ psi.*[2300, 2400]
    @test data["PROPS"]["VFPPROD"][3].alq_type == Symbol("")
    @test only(data["SOLUTION"]["PDVD"]) ≈ [1200*0.3048 2010psi; 1300*0.3048 2020psi]
    steps = data["SCHEDULE"]["STEPS"]
    @test only(steps[1]["WCONPROD"])[10] ≈ 1500psi
    @test only(steps[1]["WVFPDP"])[2:3] ≈ [-50psi, 0.75]
    @test steps[2]["VFPINJ"][2].values == fill(3e6, 1, 1)
    @test_throws ArgumentError parse_vfp_deck(replace(deck, "1000 2000 /" => "1000 1000 /"))
    @test_throws ArgumentError parse_vfp_deck(replace(deck, "1 2*2000 /" => "2 2*2000 /"))
    @test_throws ArgumentError parse_vfp_deck(replace(deck, "1 2*2000 /" => "1 2000 /"))
end
