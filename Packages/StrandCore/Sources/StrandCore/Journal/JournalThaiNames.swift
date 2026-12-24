import Foundation

// JournalThaiNames.swift — the journal's names in Thai.
//
// Pulsar's own, beside `JournalBehaviourNames`' tables rather than as a further column in each of their rows,
// so NOOP Forge's updates to those tables merge cleanly.
//
// Analysis migration required: no. Display names only.
enum JournalThaiNames {

    static func applies(_ languageTag: String) -> Bool { languageTag.lowercased().hasPrefix("th") }

    static let behaviours: [String: String] = [
        "caffeine": "คาเฟอีน", "caffeine_late": "คาเฟอีนตอนเย็น", "alcohol": "แอลกอฮอล์",
        "enough_water": "ดื่มน้ำพอ", "alcohol_late": "แอลกอฮอล์ก่อนนอน",
        "breakfast": "มื้อเช้า", "lunch": "มื้อเที่ยง", "dinner": "มื้อเย็น", "late_meal": "กินใกล้เวลานอน",
        "meals_daytime": "กินทุกมื้อตอนกลางวัน", "snacks": "กินจุกจิก", "cravings": "อยากอาหาร",
        "intermittent_fasting": "ทำ IF", "keto": "คีโต", "fruit_veg": "ผักและผลไม้", "fibre": "ใยอาหาร",
        "dairy": "นมและผลิตภัณฑ์นม", "meat": "เนื้อสัตว์", "added_sugar": "น้ำตาลเติม",
        "avoided_processed": "เลี่ยงอาหารแปรรูป", "counted_calories": "นับแคลอรี", "protein": "โปรตีน",
        "fat": "ไขมัน", "carbs": "คาร์บ", "takeout": "อาหารนอกบ้าน", "fatty_fish": "ปลาไขมันสูง",
        "magnesium": "แมกนีเซียม", "zinc": "สังกะสี", "vitamin_d": "วิตามินดี", "multivitamin": "วิตามินรวม",
        "fish_oil": "น้ำมันปลา (โอเมก้า 3)", "creatine": "ครีเอทีน", "probiotic": "โพรไบโอติก",
        "melatonin": "เมลาโทนิน", "ashwagandha": "อัชวกันดา", "rhodiola": "โรดิโอลา", "cbd": "CBD",
        "glycine": "ไกลซีน", "l_theanine": "แอล-ธีอะนีน", "valerian": "วาเลอเรียน", "iron": "ธาตุเหล็ก",
        "adhd_medication": "ยาสมาธิสั้น", "pain_relief": "ยาแก้ปวดหรือแก้อักเสบ", "sleep_medication": "ยาช่วยนอน",
        "screen_in_bed": "ดูจอบนเตียง", "read_in_bed": "อ่านหนังสือบนเตียง", "sleep_sounds": "เปิดเสียงตอนนอน",
        "earplugs": "ที่อุดหู", "shared_bed": "นอนกับคนอื่น", "sexual_activity": "มีเพศสัมพันธ์หรือช่วยตัวเอง",
        "busy_late": "ทำงานหรือเล่นเกมดึก", "todo_list": "จดสิ่งที่ต้องทำก่อนนอน", "warm_bath": "อาบน้ำอุ่นตอนเย็น",
        "bright_light_evening": "แสงจ้าตอนเย็น", "light_while_sleeping": "เปิดไฟนอน", "bedroom_warm": "ห้องนอนร้อน",
        "noisy_night": "กลางคืนเสียงดัง", "sleep_mask": "ผ้าปิดตา", "pet_in_bed": "สัตว์เลี้ยงบนเตียง",
        "slept_elsewhere": "นอนต่างที่", "sleep_quality_felt": "รู้สึกว่าหลับดีแค่ไหน",
        "zone2": "ฝึกโซน 2", "stretching": "ยืดเหยียด", "sauna": "ซาวน่า", "cold_exposure": "อาบน้ำเย็นหรือแช่น้ำแข็ง",
        "hyperbaric": "ห้องออกซิเจนแรงดันสูง", "meditation": "ทำสมาธิ", "breathing": "ฝึกหายใจ",
        "outdoors": "อยู่กลางแจ้ง", "morning_light": "แดดตอนเช้า", "nap": "งีบ", "nap_long": "งีบนาน",
        "strength_training": "เวต", "late_workout": "ออกกำลังกายใกล้เวลานอน", "massage": "นวดหรือโฟมโรล",
        "muscle_soreness": "ปวดกล้ามเนื้อ",
        "sick": "ป่วย", "bloating": "ท้องอืด", "palpitations": "ใจสั่น", "headache": "ปวดหัว", "migraine": "ไมเกรน",
        "vaccination": "ฉีดวัคซีน", "pain": "เจ็บปวด", "allergy_symptoms": "ภูมิแพ้", "tiredness": "ความเหนื่อยล้า",
        "mood": "อารมณ์", "tension": "ความตึงเครียด", "energy": "พลัง", "emotionally_stable": "อารมณ์มั่นคง",
        "motivated": "มีแรงจูงใจ", "goal_progress": "คืบหน้าในเป้าหมาย", "challenges": "เจอเรื่องท้าทาย",
        "learned_something": "ได้เรียนรู้", "gratitude": "รู้สึกขอบคุณ", "wrote_thoughts": "เขียนความคิด",
        "therapy": "พบนักบำบัด", "life_in_control": "ควบคุมชีวิตได้", "optimism": "มองโลกในแง่ดี",
        "enough_resources": "มีพอสำหรับเป้าหมาย", "went_to_bed_upset": "เข้านอนทั้งที่ไม่สบายใจ",
        "worried_in_bed": "กังวลบนเตียง", "work_pressure": "งานกดดัน", "social_contact": "เจอครอบครัวหรือเพื่อน",
        "social_life": "ชีวิตสังคมดี", "home_office": "ทำงานที่บ้าน", "travel": "เดินทาง", "single": "โสด",
        "jet_lag": "เจ็ตแล็ก", "high_altitude": "อยู่ที่สูง", "day_off": "วันหยุด", "night_shift": "กะดึกหรือกะเช้ามืด",
        "period": "ประจำเดือน", "period_pain": "ปวดประจำเดือน", "pms_symptoms": "อาการก่อนมีประจำเดือน",
        "hormonal_contraception": "ยาคุมฮอร์โมน", "hot_flushes": "ร้อนวูบวาบ",
        "nicotine": "นิโคติน", "cannabis": "กัญชา",
    ]

    static let categories: [String: String] = [
        "drinks": "เครื่องดื่ม", "food": "อาหาร", "supplements": "อาหารเสริม", "medication": "ยา",
        "sleepEvening": "การนอนและช่วงเย็น", "movement": "ขยับและฟื้นตัว", "body": "ร่างกายและสุขภาพ",
        "mind": "จิตใจและอารมณ์", "life": "ชีวิตและสิ่งรอบตัว", "cycle": "รอบเดือน", "other": "อื่นๆ",
    ]

    static let scaleSteps: [String: [String]] = [
        "sleep_quality_felt": ["แย่มาก", "แย่", "พอใช้", "ดี", "ดีมาก"],
        "muscle_soreness": ["ไม่ปวด", "นิดหน่อย", "พอสมควร", "ปวดมาก", "ปวดมากที่สุด"],
        "tiredness": ["สดชื่นมาก", "สดชื่น", "เหนื่อยนิดหน่อย", "เหนื่อย", "หมดแรง"],
        "mood": ["แย่มาก", "แย่", "เฉยๆ", "ดี", "ดีมาก"],
        "tension": ["สงบมาก", "สงบ", "ตึงนิดหน่อย", "ตึง", "ตึงมาก"],
        "energy": ["หมดแรง", "เหนื่อย", "พอไหว", "มีแรง", "เต็มเปี่ยม"],
    ]

    static let units: [String: String] = ["drinks": "แก้ว"]

    static let presets: [String: String] = [
        "coffee_cup": "กาแฟหนึ่งแก้ว", "espresso": "เอสเปรสโซ", "tea_cup": "ชาหนึ่งแก้ว", "cola": "โคล่า",
        "pre_workout": "พรีเวิร์กเอาต์", "energy_drink": "เครื่องดื่มชูกำลัง", "beer_large": "เบียร์แก้วใหญ่",
        "beer_small": "เบียร์แก้วเล็ก", "wine_glass": "ไวน์หนึ่งแก้ว", "spirit_shot": "เหล้าหนึ่งช็อต",
    ]
}
