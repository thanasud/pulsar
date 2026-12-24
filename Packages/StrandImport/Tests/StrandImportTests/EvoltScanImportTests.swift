import XCTest
@testable import StrandImport

final class EvoltScanImportTests: XCTestCase {
    private static let sampleSheet = """
    YOUR VOLT 360 BODY SCAN
    DATE
    DATE
    NAME
    NAME
    25-03-2025 18:20 Jane Example
    HEIGHT
    HEIGHT
    WEIGHT
    WEIGHT
    AGE
    AGE
    GENDER
    GENDER
    170 cm 70.0 kg 35 Female
    YOUR BODY COMPOSITION
    1. LEAN BODY MASS KG/LBS
    1. LEAN BODY MASS KG/LBS
    6. BODY FAT MASS KG/LBS
    6. BODY FAT MASS KG/LBS
    11. VISCERAL FAT LEVEL
    11. VISCERAL FAT LEVEL
    50.0 / Optimal [43.5 - 53.1] 20.0 / Over [8.2 - 12.2] 6 / Optimal
    16. BIO AGE
    16. BIO AGE
    2. SKELETAL MUSCLE MASS KG/LBS
    2. SKELETAL MUSCLE MASS KG/LBS
    7. SUBCUTANEOUS FAT MASS KG/LBS/%
    7. SUBCUTANEOUS FAT MASS KG/LBS/%
    12. INTRACELLULAR FLUID (ICF) KG/LBS
    12. INTRACELLULAR FLUID (ICF) KG/LBS
    27.5 / Optimal [24.0 - 29.0] 17.0 [ 24.3% ] 22.1 [ 61% ]
    36
    3. PROTEIN KG/LBS
    3. PROTEIN KG/LBS
    8. VISCERAL FAT MASS KG/LBS/%
    8. VISCERAL FAT MASS KG/LBS/%
    13. EXTRACELLULAR FLUID (ECF) KG/LBS
    13. EXTRACELLULAR FLUID (ECF) KG/LBS
    10.0 / Optimal [8.0 - 11.0] 3.0 [ 4.3% ] 14.4 [ 39% ]
    17. BWI® SCORE
    17. BWI® SCORE
    4. MINERAL KG/LBS
    4. MINERAL KG/LBS
    9. VISCERAL FAT AREA cm2
    9. VISCERAL FAT AREA cm2
    14. BMR [BASAL METABOLIC RATE]
    14. BMR [BASAL METABOLIC RATE]
    3.5 / Under [3.6 - 4.0] 80 / Under [90 - 100] 1450 kCal
    7.5
    10
    5. TOTAL BODY WATER KG/LBS
    5. TOTAL BODY WATER KG/LBS
    10. TOTAL BODY FAT PERCENTAGE
    10. TOTAL BODY FAT PERCENTAGE
    15. TEE (Total Energy Expenditure)
    15. TEE (Total Energy Expenditure)
    36.5 / Optimal [32.0 - 38.0] 28.6% / Over [18 - 28] 1900 kCal
    18. SEGMENTAL ANALYSIS
    18. SEGMENTAL ANALYSIS
    UPPER - LOWER
    UPPER - LOWER
    LEAN MASS KG/LBS
    LEAN MASS KG/LBS
    FAT MASS KG/LBS
    FAT MASS KG/LBS
    LEFT ARM
    LEFT ARM
    RIGHT ARM
    RIGHT ARM
    LEAN MASS KG/LBS
    LEAN MASS KG/LBS FAT MASS KG/LBS
    2.60 / Under [2.70 - 3.10] 1.40 / Over [0.80 - 1.20] 2.70 / Optimal [2.70 - 3.10] 1.50 / Over [0.80 - 1.20]
    LEAN MASS KG/LBS LEAN MASS KG/LBS FAT MASS KG/LBS
    FAT MASS KG/LBS
    TORSO
    TORSO
    19. ABDOMINAL CIRCUMFERENCE 20. WAIST TO HIP RATIO
    19. ABDOMINAL CIRCUMFERENCE 20. WAIST TO HIP RATIO
    23.50 / Optimal [22.00 - 25.00] 9.80 / Over [5.00 - 8.00] 80.0 cm (Less than 88 cm) 0.82 / Optimal LEAN MASS KG/LBS LEAN MASS KG/LBS FAT MASS KG/LBS
    FAT MASS KG/LBS
    LEFT LEG
    LEFT LEG
    8.40 / Optimal [8.00 - 9.50] 3.40 / Over [2.00 - 3.00] 8.50 / Optimal [8.00 - 9.5]
    RIGHT LEG
    RIGHT LEG
    LEAN MASS KG/LBS
    LEAN MASS KG/LBS FAT MASS KG/LBS
    [2.00 - 3.00] 3.50 / Over [2.00 - 3.00]
    YOUR YOUR CALORIE RECOMMENDATIONS AND MACRONUTRIENT PROFILE BASED ON YOUR BODY SCAN AND GOALS.
    150g - 180g (30%) 150g - 200g (40%) 1500 - 1700 50g - 60g (30%)
    18. SEGMENTAL ANALYSIS
    Shows the lean and fat mass of each arm, each leg and the torso. Water is 50-65% of the body.
    """

    func testParsesFullEvoltSheetWithSegmentsAndDate() throws {
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: Self.sampleSheet))
        XCTAssertEqual(scan.date.year, 2025)
        XCTAssertEqual(scan.date.month, 3)
        XCTAssertEqual(scan.date.day, 25)

        let byKey = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.markerKey, $0) })
        XCTAssertEqual(scan.candidates.count, 22)
        XCTAssertEqual(byKey["height"]?.value, 170)
        XCTAssertEqual(byKey["weight"]?.value, 70.0)
        XCTAssertEqual(byKey["lean_mass"]?.value, 50.0)
        XCTAssertEqual(byKey["fat_mass"]?.value, 20.0)
        XCTAssertEqual(byKey["visceral_fat_level"]?.value, 6)
        XCTAssertEqual(byKey["skeletal_muscle"]?.value, 27.5)
        XCTAssertEqual(byKey["subcutaneous_fat_mass"]?.value, 17.0)
        XCTAssertEqual(byKey["visceral_fat_mass"]?.value, 3.0)
        XCTAssertEqual(byKey["visceral_fat_area"]?.value, 80)
        XCTAssertEqual(byKey["scan_bmr"]?.value, 1450)
        XCTAssertEqual(byKey["body_water"]?.value, 36.5)
        XCTAssertEqual(byKey["body_fat"]?.value, 28.6)
        XCTAssertEqual(byKey["lean_arm_l"]?.value, 2.60)
        XCTAssertEqual(byKey["fat_arm_l"]?.value, 1.40)
        XCTAssertEqual(byKey["lean_arm_r"]?.value, 2.70)
        XCTAssertEqual(byKey["fat_arm_r"]?.value, 1.50)
        XCTAssertEqual(byKey["lean_torso"]?.value, 23.50)
        XCTAssertEqual(byKey["fat_torso"]?.value, 9.80)
        XCTAssertEqual(byKey["lean_leg_l"]?.value, 8.40)
        XCTAssertEqual(byKey["fat_leg_l"]?.value, 3.40)
        XCTAssertEqual(byKey["lean_leg_r"]?.value, 8.50)
        XCTAssertEqual(byKey["fat_leg_r"]?.value, 3.50)
    }

    func testDayFirstDateIsMarchFifth() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "25-03-2025", with: "05-03-2025")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.date.year, 2025)
        XCTAssertEqual(scan.date.month, 3)
        XCTAssertEqual(scan.date.day, 5)
    }

    func testInvalidDateReturnsNil() {
        let text = Self.sampleSheet.replacingOccurrences(of: "25-03-2025", with: "31-02-2025")
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    func testDecimalCommaWorks() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "28.6%", with: "28,6%")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.first { $0.markerKey == "body_fat" }?.value, 28.6)
    }

    func testWrongLeanPlusFatTotalReturnsNil() {
        let text = Self.sampleSheet.replacingOccurrences(of: "50.0 / Optimal", with: "48.0 / Optimal")
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    func testBodyFatPercentOffByMoreThanOneReturnsNil() {
        let text = Self.sampleSheet.replacingOccurrences(of: "28.6% / Over", with: "30.0% / Over")
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    func testMissingSegmentLeavesOutAllTen() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "3.50 / Over [2.00 - 3.00]", with: "")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.count, 12)
        XCTAssertFalse(scan.candidates.contains { $0.markerKey.hasPrefix("lean_arm") || $0.markerKey.hasPrefix("fat_leg") })
    }

    func testSegmentsThatDoNotAddUpLeaveOutAllTen() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "23.50 / Optimal", with: "10.00 / Optimal")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.count, 12)
    }

    /// The scan has no segment for the head: on a real sheet the lean parts come to 84 % of the total.
    func testSegmentsWithoutTheHeadAreKept() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "23.50 / Optimal", with: "19.50 / Optimal")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.count, 22)
    }

    func testUnclosedBracketDoesNotTrapOrMisparse() {
        let text = Self.sampleSheet.replacingOccurrences(of: "[43.5 - 53.1]", with: "[43.5 - 53.1")
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    func testNormalBloodTestReturnsNil() {
        let text = """
        Ferritin: 42 µg/L (reference 15-150)
        HbA1c 34 mmol/mol
        Vitamin D 74 nmol/L
        """
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    func testOversizedTextReturnsNil() {
        let text = Self.sampleSheet + String(repeating: "x", count: LabReportTextImport.maxCharacters)
        XCTAssertNil(EvoltScanImport.parse(text: text))
    }

    /// The labels come twice and in any order; only the value rows count.
    func testTheOrderOfTheLabelsDoesNotMatter() throws {
        let text = Self.sampleSheet
            .replacingOccurrences(of: "1. LEAN BODY MASS KG/LBS\n6. BODY FAT", with: "6. BODY FAT")
            .replacingOccurrences(of: "11. VISCERAL FAT LEVEL\n50.0", with: "11. VISCERAL FAT LEVEL\n1. LEAN BODY MASS KG/LBS\n50.0")
        XCTAssertNotEqual(text, Self.sampleSheet)
        XCTAssertEqual(EvoltScanImport.parse(text: text), EvoltScanImport.parse(text: Self.sampleSheet))
    }

    func testAThousandsCommaInTheBasalRate() throws {
        let text = Self.sampleSheet.replacingOccurrences(of: "1450 kCal", with: "1,450 kCal")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.first { $0.markerKey == "scan_bmr" }?.value, 1450)
    }

    func testReorderedLabelsStillParse() throws {
        let text = Self.sampleSheet
            .replacingOccurrences(of: "1. LEAN BODY MASS KG/LBS", with: "LEAN BODY MASS")
            .replacingOccurrences(of: "YOUR VOLT 360 BODY SCAN", with: "EVOLT 360 BODY SCAN")
        let scan = try XCTUnwrap(EvoltScanImport.parse(text: text))
        XCTAssertEqual(scan.candidates.count, 22)
    }
}
