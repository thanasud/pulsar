import XCTest
@testable import StrandImport

final class NutritionLabelParserTests: XCTestCase {
    func testGermanTableReadRowByRow() {
        let reading = NutritionLabelParser.parse(lines: [
            "Nährwertangaben", "pro 100 g", "pro Portion (40 g)",
            "Energie 1799 kJ / 430 kcal 720 kJ / 172 kcal",
            "Fett 15 g 6,0 g",
            "davon gesättigte Fettsäuren 2,1 g 0,8 g",
            "Kohlenhydrate 62 g 25 g",
            "davon Zucker 18 g 7,2 g",
            "Ballaststoffe 7,5 g 3,0 g",
            "Eiweiß 9,0 g 3,6 g",
            "Salz 0,30 g 0,12 g",
        ])
        XCTAssertEqual(reading.per100["energy_kcal"], 430)
        XCTAssertEqual(reading.per100["fat_g"], 15)
        XCTAssertEqual(reading.per100["sat_fat_g"], 2.1)
        XCTAssertEqual(reading.per100["carbs_g"], 62)
        XCTAssertEqual(reading.per100["sugar_g"], 18)
        XCTAssertEqual(reading.per100["fiber_g"], 7.5)
        XCTAssertEqual(reading.per100["protein_g"], 9)
        XCTAssertEqual(reading.per100["salt_g"], 0.3)
        XCTAssertEqual(reading.per100["sodium_mg"]!, 120, accuracy: 1e-9)
        XCTAssertEqual(reading.servingAmount, 40)
        XCTAssertEqual(reading.basis, .per100g)
        XCTAssertTrue(reading.isComplete)
    }

    func testEnglishLabelWithOnlyKilojoulesAndTraces() {
        let reading = NutritionLabelParser.parse(lines: [
            "Typical values per 100ml", "Energy 180kJ", "Fat 0g", "of which saturates 0g",
            "Carbohydrate 10.6g", "of which sugars 10.6g", "Protein <0.5g", "Salt traces",
        ])
        XCTAssertEqual(reading.basis, .per100ml)
        XCTAssertEqual(reading.per100["energy_kcal"], 43)
        XCTAssertEqual(reading.per100["protein_g"], 0.5)
        XCTAssertEqual(reading.per100["salt_g"], 0)
        XCTAssertEqual(reading.per100["sat_fat_g"], 0)
        XCTAssertTrue(reading.isComplete)
    }

    func testLabelsAndNumbersReadAsTwoColumns() {
        let reading = NutritionLabelParser.parse(lines: [
            "Brennwert", "Fett", "Kohlenhydrate", "Eiweiß",
            "1569 kJ / 375 kcal", "3,1 g", "70 g", "12 g",
        ])
        XCTAssertEqual(reading.per100["energy_kcal"], 375)
        XCTAssertEqual(reading.per100["fat_g"], 3.1)
        XCTAssertEqual(reading.per100["carbs_g"], 70)
        XCTAssertEqual(reading.per100["protein_g"], 12)
    }

    func testImpossibleValuesAreDropped() {
        let reading = NutritionLabelParser.parse(lines: ["Fett 150 g", "Energie 5000 kcal", "Eiweiß 12 g"])
        XCTAssertNil(reading.per100["fat_g"])
        XCTAssertNil(reading.per100["energy_kcal"])
        XCTAssertEqual(reading.per100["protein_g"], 12)
        XCTAssertFalse(reading.isComplete)
    }

    func testThaiLabelPerServingScaledTo100g() {
        let reading = NutritionLabelParser.parse(lines: [
            "ข้อมูลโภชนาการ",
            "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)",
            "จำนวนหน่วยบริโภคต่อซอง : 1",
            "คุณค่าทางโภชนาการต่อหนึ่งหน่วยบริโภค",
            "พลังงานทั้งหมด 150 กิโลแคลอรี (พลังงานจากไขมัน 70 กิโลแคลอรี)",
            "ร้อยละของปริมาณที่แนะนำต่อวัน *",
            "ไขมันทั้งหมด 8 ก. 12%",
            "ไขมันอิ่มตัว 3.5 ก. 18%",
            "ไขมันทรานส์ 0 ก.",
            "โคเลสเตอรอล 0 มก. 0%",
            "โปรตีน 2 ก.",
            "คาร์โบไฮเดรตทั้งหมด 18 ก. 6%",
            "ใยอาหาร 1 ก. 4%",
            "น้ำตาล 5 ก.",
            "โซเดียม 210 มก. 11%",
        ])
        XCTAssertEqual(reading.basis, .per100g)
        XCTAssertEqual(reading.servingAmount, 30)
        XCTAssertEqual(reading.per100["energy_kcal"], 500)
        XCTAssertEqual(reading.per100["fat_g"], 26.7)
        XCTAssertEqual(reading.per100["sat_fat_g"], 11.7)
        XCTAssertEqual(reading.per100["protein_g"], 6.7)
        XCTAssertEqual(reading.per100["carbs_g"], 60)
        XCTAssertEqual(reading.per100["fiber_g"], 3.3)
        XCTAssertEqual(reading.per100["sugar_g"], 16.7)
        XCTAssertEqual(reading.per100["sodium_mg"], 700)
        XCTAssertEqual(reading.per100["salt_g"], 1.75)
        XCTAssertTrue(reading.isComplete)
    }

    func testThaiDrinkServingInMillilitres() {
        let reading = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 กล่อง (200 มล.)",
            "พลังงานทั้งหมด 120 กิโลแคลอรี",
            "ไขมันทั้งหมด 2 ก.",
            "โปรตีน 4 ก.",
            "คาร์โบไฮเดรตทั้งหมด 22 ก.",
        ])
        XCTAssertEqual(reading.basis, .per100ml)
        XCTAssertEqual(reading.servingAmount, 200)
        XCTAssertEqual(reading.per100["energy_kcal"], 60)
        XCTAssertEqual(reading.per100["fat_g"], 1)
        XCTAssertEqual(reading.per100["protein_g"], 2)
        XCTAssertEqual(reading.per100["carbs_g"], 11)
    }

    func testThaiLabelWithoutGramsStaysUnscaled() {
        let reading = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 ชิ้น",
            "พลังงานทั้งหมด 150 กิโลแคลอรี",
            "ไขมันทั้งหมด 8 ก.",
            "โปรตีน 2 ก.",
            "คาร์โบไฮเดรตทั้งหมด 18 ก.",
        ])
        XCTAssertEqual(reading.basis, .per100g)
        XCTAssertNil(reading.servingAmount)
        XCTAssertEqual(reading.per100["energy_kcal"], 150)
        XCTAssertEqual(reading.per100["fat_g"], 8)
        XCTAssertEqual(reading.per100["protein_g"], 2)
        XCTAssertEqual(reading.per100["carbs_g"], 18)
    }

    func testThaiLabelWith100gColumnIsNotScaled() {
        let reading = NutritionLabelParser.parse(lines: [
            "คุณค่าทางโภชนาการต่อ 100 กรัม",
            "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)",
            "พลังงาน 150 กิโลแคลอรี",
            "ไขมันทั้งหมด 8 ก.",
            "โปรตีน 2 ก.",
            "คาร์โบไฮเดรตทั้งหมด 18 ก.",
            "โซเดียม 210 มก.",
        ])
        XCTAssertEqual(reading.basis, .per100g)
        XCTAssertEqual(reading.servingAmount, 30)
        XCTAssertEqual(reading.per100["energy_kcal"], 150)
        XCTAssertEqual(reading.per100["fat_g"], 8)
        XCTAssertEqual(reading.per100["protein_g"], 2)
        XCTAssertEqual(reading.per100["carbs_g"], 18)
        XCTAssertEqual(reading.per100["sodium_mg"], 210)
    }

    func testUSLabelPerServingIgnoresCaloriesFromFatAndTransFat() {
        let reading = NutritionLabelParser.parse(lines: [
            "Serving size 1 bar (40g)",
            "Amount per serving",
            "Calories 150",
            "Calories from Fat 70",
            "Total Fat 8g",
            "Saturated Fat 3g",
            "Trans Fat 0g",
            "Cholesterol 10mg",
            "Sodium 120mg",
            "Total Carbohydrate 20g",
            "Dietary Fiber 2g",
            "Total Sugars 8g",
            "Added Sugars 5g",
            "Protein 5g",
            "Based on a 2,000 calories a day diet",
        ])
        XCTAssertEqual(reading.basis, .per100g)
        XCTAssertEqual(reading.servingAmount, 40)
        XCTAssertEqual(reading.per100["energy_kcal"], 375)
        XCTAssertEqual(reading.per100["fat_g"], 20)
        XCTAssertEqual(reading.per100["sat_fat_g"], 7.5)
        XCTAssertEqual(reading.per100["sodium_mg"], 300)
        XCTAssertEqual(reading.per100["salt_g"], 0.75)
        XCTAssertEqual(reading.per100["carbs_g"], 50)
        XCTAssertEqual(reading.per100["fiber_g"], 5)
        XCTAssertEqual(reading.per100["sugar_g"], 20)
        XCTAssertEqual(reading.per100["protein_g"], 12.5)
    }

    func testSodiumRoundingAndDerivedSalt() {
        let reading = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)",
            "โซเดียม 100 มก.",
        ])
        XCTAssertEqual(reading.per100["sodium_mg"], 333)
        XCTAssertEqual(reading.per100["salt_g"], 0.83)
    }

    func testDecomposedThaiSugarBothForms() {
        let nikhahitFirst = NutritionLabelParser.parse(lines: ["น\u{0E4D}\u{0E49}\u{0E32}ตาล 5 ก."])
        let toneAfterSaraAm = NutritionLabelParser.parse(lines: ["น\u{0E33}\u{0E49}ตาล 5 ก."])
        XCTAssertEqual(nikhahitFirst.per100["sugar_g"], 5)
        XCTAssertEqual(toneAfterSaraAm.per100["sugar_g"], 5)
    }

    func testThaiDigitsAreNormalised() {
        let reading = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : ๑ ซอง (๓๐ กรัม)",
            "พลังงานทั้งหมด ๑๕๐ กิโลแคลอรี",
            "โปรตีน ๒ ก.",
            "โซเดียม ๒๑๐ มก.",
        ])
        XCTAssertEqual(reading.servingAmount, 30)
        XCTAssertEqual(reading.per100["energy_kcal"], 500)
        XCTAssertEqual(reading.per100["protein_g"], 6.7)
        XCTAssertEqual(reading.per100["sodium_mg"], 700)
    }

    func testPlausibilityFilterRunsAfterScaling() {
        let tooHigh = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)",
            "ไขมันทั้งหมด 35 ก.",
        ])
        XCTAssertNil(tooHigh.per100["fat_g"])

        let validLargeServing = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 กล่อง (400 กรัม)",
            "คาร์โบไฮเดรตทั้งหมด 120 ก.",
        ])
        XCTAssertEqual(validLargeServing.per100["carbs_g"], 30)
    }

    func testStandaloneEnergyFromFatLineIsIgnored() {
        let reading = NutritionLabelParser.parse(lines: [
            "พลังงานจากไขมัน 70 กิโลแคลอรี",
            "โปรตีน 5 ก.",
        ])
        XCTAssertNil(reading.per100["energy_kcal"])
        XCTAssertNil(reading.per100["fat_g"])
        XCTAssertEqual(reading.per100["protein_g"], 5)
    }

    func testTwoColumnThaiLabelWithIgnoredRows() {
        let reading = NutritionLabelParser.parse(lines: [
            "ไขมันทั้งหมด", "ไขมันทรานส์", "โคเลสเตอรอล", "โปรตีน",
            "8 ก.", "0 ก.", "15 มก.", "6 ก.",
        ])
        XCTAssertEqual(reading.per100["fat_g"], 8)
        XCTAssertEqual(reading.per100["protein_g"], 6)
        XCTAssertNil(reading.per100["sat_fat_g"])
    }

    func testThaiThousandsSeparatorInSodium() {
        let reading = NutritionLabelParser.parse(lines: ["โซเดียม 1,240 มก."])
        XCTAssertEqual(reading.per100["sodium_mg"], 1240)
    }

    func testNutrientLineDoesNotSupplyServingSize() {
        let reading = NutritionLabelParser.parse(lines: [
            "Serving size 1 bar",
            "Amount per serving",
            "Total Fat 8g",
        ])
        XCTAssertNil(reading.servingAmount)
        XCTAssertEqual(reading.per100["fat_g"], 8)
    }

    func testNetWeightOf100GramsIsNoColumn() {
        for pack in ["น้ำหนักสุทธิ 100 กรัม", "Net weight 100 g", "Net wt. 100g"] {
            let reading = NutritionLabelParser.parse(lines: [pack, "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)", "โปรตีน 3 ก."])
            XCTAssertEqual(reading.per100["protein_g"], 10, pack)
        }
    }

    func testServingWrittenOtherWays() {
        for (line, grams) in [("หนึ่งหน่วยบริโภค : 1 ซอง (ประมาณ 30 กรัม)", 30.0), ("หนึ่งหน่วยบริโภค 1 ซอง 25 กรัม", 25),
                              ("ขนาดหนึ่งหน่วยบริโภค 1/2 ถ้วย (55 ก.)", 55), ("Serving size 2/3 cup (55 g)", 55),
                              ("Serving size: 12.5 g", 12.5)] {
            XCTAssertEqual(NutritionLabelParser.parse(lines: [line]).servingAmount, grams, line)
        }
    }

    func testFootnotesGiveNoValues() {
        let reading = NutritionLabelParser.parse(lines: [
            "หนึ่งหน่วยบริโภค : 1 ซอง (30 กรัม)", "โปรตีน 3 ก.",
            "ผู้ที่ต้องการ พลังงานวันละ 2,000 กิโลแคลอรี ควรได้รับสารอาหารต่าง ๆ ดังนี้",
            "พลังงาน (กิโลแคลอรี) ต่อกรัม : ไขมัน = 9 ; โปรตีน = 4 ; คาร์โบไฮเดรต = 4",
        ])
        XCTAssertEqual(reading.per100, ["protein_g": 10])
    }

    func testAnAmountWithAnotherUnitIsNoEnergy() {
        XCTAssertNil(NutritionLabelParser.parse(lines: ["Calories 150g"]).per100["energy_kcal"])
    }
}
