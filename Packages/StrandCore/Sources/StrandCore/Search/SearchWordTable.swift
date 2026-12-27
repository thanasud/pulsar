import Foundation

// SearchWordTable.swift: what people call the things the app's search can find, in every language the app offers.
//
// Outside the string catalogue on purpose, as `JournalWordingTable` is: these words are never shown, a language may
// need three of them where another needs one, and many are the same in several languages. The English words are the
// search words the pages and settings already carry on both phones (`Tools/test_search_words.py` checks that each
// group finds something there); the others are the everyday words for the same thing, written by the project and not
// taken from another product.
//
// Analysis migration required: no.
// i18n: table

/// One thing people look for, by all its names.
public struct SearchConcept: Sendable {
    /// The English words, as the pages and settings carry them.
    public let english: [String]
    /// The words in the other offered languages, by language code. Chinese holds both scripts.
    public let others: [String: [String]]

    init(_ english: String, de: String, es: String, fr: String, it: String, pl: String, pt: String, ru: String, zh: String) {
        func list(_ text: String) -> [String] { text.components(separatedBy: "|") }
        self.english = list(english)
        others = ["de": list(de), "es": list(es), "fr": list(fr), "it": list(it), "pl": list(pl), "pt": list(pt),
                  "ru": list(ru), "zh": list(zh)]
    }
}

public enum SearchWordTable {

    /// The words that mean what `phrase` (folded, as words) means, in English and in the reader's language: every word
    /// of each group the phrase names. In any language a complete word names its group, alone or inside a longer phrase
    /// (someone may keep the app in English and still type "Blutdruck"). In the reader's own language the start of a word
    /// does too, from three letters on, so the list fills while typing. English words count only when complete, since the
    /// rows carry those already.
    static func terms(for phrase: String, language: String) -> [String] {
        guard !phrase.isEmpty else { return [] }
        let unspaced = SearchWords.isUnspaced(phrase)
        let startCounts = phrase.count >= (unspaced ? 1 : 3)
        let padded = " " + phrase + " "
        // An English word that another language borrowed ("Strap" in German) stays an English word: inside a longer
        // phrase it does not speak for the words beside it.
        func complete(_ word: String, borrowed: Bool) -> Bool {
            word == phrase || (word.count > 3 && !borrowed && padded.contains(" " + word + " "))
                || (unspaced && word.count > 1 && SearchWords.isUnspaced(word) && phrase.contains(word))
        }
        func begins(_ word: String) -> Bool { word.hasPrefix(phrase) || word.contains(" " + phrase) }
        return folded.filter { group in
            group.english.contains(phrase)
                || group.others.contains { $0.value.contains { complete($0, borrowed: group.english.contains($0)) } }
                || (startCounts && group.others[language]?.contains(where: begins) == true)
        }.flatMap { $0.english + ($0.others[language] ?? []) }
    }

    private static let folded: [(english: [String], others: [String: [String]])] = concepts.map { concept in
        func fold(_ words: [String]) -> [String] { words.map { SearchWords.words(SearchWords.fold($0)) } }
        return (fold(concept.english), concept.others.mapValues(fold))
    }

    public static let concepts: [SearchConcept] = [
        // MARK: Body and health
        .init("blood pressure|bp|hypertension", de: "Blutdruck|Bluthochdruck", es: "presión arterial|tensión arterial|hipertensión",
              fr: "tension artérielle|pression artérielle|hypertension", it: "pressione sanguigna|pressione arteriosa|ipertensione",
              pl: "ciśnienie krwi|ciśnienie|nadciśnienie", pt: "pressão arterial|tensão arterial|hipertensão",
              ru: "давление|артериальное давление|гипертония", zh: "血压|血壓|高血压|高血壓"),
        .init("blood tests|biomarkers|lab results|cholesterol", de: "Blutwerte|Blutbild|Laborwerte|Blutuntersuchung|Cholesterin",
              es: "análisis de sangre|analítica|colesterol", fr: "analyse de sang|prise de sang|bilan sanguin|cholestérol",
              it: "esami del sangue|analisi del sangue|colesterolo", pl: "badania krwi|wyniki badań|cholesterol|morfologia",
              pt: "análises ao sangue|análises clínicas|colesterol", ru: "анализ крови|анализы|холестерин",
              zh: "验血|驗血|血液检查|血液檢查|化验|化驗|胆固醇|膽固醇"),
        .init("weight|weigh-in", de: "Gewicht|Körpergewicht|Waage|abwiegen|wiegen", es: "peso|báscula|pesarse",
              fr: "poids|balance|pesée", it: "peso|bilancia|pesarsi", pl: "waga|masa ciała|ważenie", pt: "peso|balança|pesagem",
              ru: "вес|весы|взвешивание", zh: "体重|體重|称重|秤重"),
        .init("body fat", de: "Körperfett|Fettanteil", es: "grasa corporal", fr: "masse grasse|graisse corporelle",
              it: "grasso corporeo|massa grassa", pl: "tkanka tłuszczowa", pt: "gordura corporal|massa gorda", ru: "жир|процент жира",
              zh: "体脂|體脂"),
        .init("waist|measurements|body measurements", de: "Bauchumfang|Taille|Umfang|Körpermaße|Maßband", es: "cintura|medidas|perímetro",
              fr: "tour de taille|mensurations", it: "girovita|misure|circonferenza", pl: "talia|obwód|wymiary", pt: "cintura|medidas|perímetro",
              ru: "талия|обхват|замеры", zh: "腰围|腰圍|围度|圍度"),
        .init("height", de: "Körpergröße|Größe", es: "altura|estatura", fr: "taille", it: "altezza|statura", pl: "wzrost", pt: "altura",
              ru: "рост", zh: "身高"),
        .init("heart rate|pulse|bpm", de: "Herzfrequenz|Puls|Herzschlag", es: "frecuencia cardíaca|pulso|pulsaciones",
              fr: "fréquence cardiaque|pouls|pulsations", it: "frequenza cardiaca|battito|pulsazioni", pl: "tętno|puls",
              pt: "frequência cardíaca|pulso|pulsação|batimentos", ru: "пульс|частота сердечных сокращений|чсс", zh: "心率|脉搏|脈搏|心跳"),
        .init("resting heart rate", de: "Ruhepuls|Ruheherzfrequenz", es: "pulso en reposo|frecuencia cardíaca en reposo",
              fr: "pouls au repos|fréquence cardiaque au repos", it: "battito a riposo|frequenza cardiaca a riposo", pl: "tętno spoczynkowe",
              pt: "frequência cardíaca em repouso|pulso em repouso", ru: "пульс в покое", zh: "静息心率|靜息心率|静止心率|靜止心率"),
        .init("heart-rate zones|zones|max heart rate", de: "Herzfrequenzzonen|Pulszonen|Pulsbereich|Maximalpuls", es: "zonas de frecuencia|zonas|pulso máximo",
              fr: "zones cardiaques|zones|fréquence maximale", it: "zone cardio|zone di frequenza|frequenza massima", pl: "strefy tętna|strefy|tętno maksymalne",
              pt: "zonas de frequência|zonas|frequência máxima", ru: "зоны пульса|пульсовые зоны|максимальный пульс", zh: "心率区间|心率區間|最大心率"),
        .init("hrv|continuous HRV", de: "Herzratenvariabilität|Herzfrequenzvariabilität", es: "variabilidad cardíaca|variabilidad de la frecuencia cardíaca|vfc",
              fr: "variabilité cardiaque|variabilité de la fréquence cardiaque|vfc", it: "variabilità cardiaca|variabilità della frequenza cardiaca",
              pl: "zmienność rytmu serca|zmienność tętna", pt: "variabilidade cardíaca|variabilidade da frequência cardíaca|vfc",
              ru: "вариабельность пульса|вариабельность сердечного ритма|всп", zh: "心率变异|心率變異|心率变异性|心率變異性"),
        .init("blood oxygen|spo2", de: "Blutsauerstoff|Sauerstoffsättigung|Sauerstoff", es: "oxígeno en sangre|saturación|oxígeno",
              fr: "oxygène sanguin|saturation|oxygène", it: "ossigeno nel sangue|saturazione|ossigeno", pl: "tlen we krwi|saturacja|natlenienie",
              pt: "oxigénio no sangue|saturação|oxigénio", ru: "кислород в крови|сатурация|кислород", zh: "血氧|氧饱和度|氧飽和度"),
        .init("skin temperature|temperature", de: "Hauttemperatur|Temperatur|Fieber", es: "temperatura de la piel|temperatura|fiebre",
              fr: "température de la peau|température|fièvre", it: "temperatura della pelle|temperatura|febbre", pl: "temperatura skóry|temperatura|gorączka",
              pt: "temperatura da pele|temperatura|febre", ru: "температура кожи|температура", zh: "皮肤温度|皮膚溫度|体温|體溫|温度|溫度"),
        .init("ecg|ekg|electrocardiogram", de: "Elektrokardiogramm", es: "electrocardiograma", fr: "électrocardiogramme", it: "elettrocardiogramma",
              pl: "elektrokardiogram", pt: "eletrocardiograma", ru: "экг|электрокардиограмма|кардиограмма", zh: "心电图|心電圖"),
        .init("heart rhythm|beat rhythm|atrial fibrillation|irregular", de: "Herzrhythmus|Vorhofflimmern|Herzrhythmusstörung|Herzstolpern",
              es: "ritmo cardíaco|arritmia|fibrilación auricular", fr: "rythme cardiaque|arythmie|fibrillation auriculaire",
              it: "ritmo cardiaco|aritmia|fibrillazione atriale", pl: "rytm serca|arytmia|migotanie przedsionków",
              pt: "ritmo cardíaco|arritmia|fibrilhação auricular", ru: "ритм сердца|аритмия|мерцательная аритмия", zh: "心律|心律不齐|心律不齊|房颤|房顫"),
        .init("stress|tension", de: "Anspannung|Stress", es: "estrés|tensión", fr: "stress|tension", it: "stress|tensione", pl: "stres|napięcie",
              pt: "stress|estresse|tensão", ru: "стресс|напряжение", zh: "压力|壓力"),
        .init("breathing|breathe", de: "Atemübung|Atmung|atmen|Entspannung", es: "respiración|respirar|relajación", fr: "respiration|respirer|relaxation",
              it: "respirazione|respirare|rilassamento", pl: "oddychanie|oddech|relaks", pt: "respiração|respirar|relaxamento",
              ru: "дыхание|дыхательные упражнения|расслабление", zh: "呼吸|放松|放鬆"),
        .init("cycle awareness|period", de: "Zyklus|Periode|Menstruation|Regel", es: "ciclo menstrual|menstruación|regla", fr: "cycle menstruel|règles|menstruation",
              it: "ciclo mestruale|mestruazioni", pl: "cykl|miesiączka|okres", pt: "ciclo menstrual|menstruação|período", ru: "цикл|менструация|месячные",
              zh: "月经|月經|生理期|周期|週期"),
        .init("illness", de: "Krankheit|krank|Erkältung", es: "enfermedad|enfermo|resfriado", fr: "maladie|malade|rhume", it: "malattia|malato|raffreddore",
              pl: "choroba|chory|przeziębienie", pt: "doença|doente|constipação", ru: "болезнь|болею|простуда", zh: "生病|疾病|感冒"),
        .init("biological age|healthspan|fitness age|age", de: "biologisches Alter|Alter|Fitnessalter|Gesundheitsspanne", es: "edad biológica|edad",
              fr: "âge biologique|âge", it: "età biologica|età", pl: "wiek biologiczny|wiek", pt: "idade biológica|idade", ru: "биологический возраст|возраст",
              zh: "生理年龄|生理年齡|年龄|年齡"),
        .init("circadian|daily rhythm|rhythm age", de: "Tagesrhythmus|innere Uhr|Biorhythmus", es: "ritmo circadiano|reloj biológico", fr: "rythme circadien|horloge biologique",
              it: "ritmo circadiano|orologio biologico", pl: "rytm dobowy|zegar biologiczny", pt: "ritmo circadiano|relógio biológico", ru: "суточный ритм|биологические часы",
              zh: "昼夜节律|晝夜節律|生物钟|生理時鐘"),

        // MARK: Sleep
        .init("sleep|deep sleep", de: "Schlaf|schlafen|Tiefschlaf|Schlafphasen", es: "sueño|dormir|sueño profundo", fr: "sommeil|dormir|sommeil profond",
              it: "sonno|dormire|sonno profondo", pl: "sen|spanie|głęboki sen", pt: "sono|dormir|sono profundo", ru: "сон|спать|глубокий сон", zh: "睡眠|睡觉|睡覺|深睡"),
        .init("jet lag|time zone|travel|trip|flight", de: "Jetlag|Zeitzone|Zeitverschiebung|Zeitumstellung|Reise|Flug|Urlaub",
              es: "desfase horario|zona horaria|viaje|vuelo", fr: "décalage horaire|fuseau horaire|voyage|vol",
              it: "fuso orario|viaggio|volo", pl: "strefa czasowa|zmiana strefy|podróż|lot", pt: "fuso horário|viagem|voo",
              ru: "часовой пояс|джетлаг|поездка|перелёт", zh: "时差|時差|时区|時區|旅行|飞行|飛行"),
        .init("weekly report|week in review|recap|summary", de: "Wochenbericht|Wochenrückblick|Rückblick|Zusammenfassung",
              es: "informe semanal|resumen semanal|resumen", fr: "rapport hebdomadaire|bilan de la semaine|résumé",
              it: "rapporto settimanale|riepilogo", pl: "raport tygodniowy|podsumowanie", pt: "relatório semanal|resumo",
              ru: "недельный отчёт|итоги недели|сводка", zh: "每周报告|每週報告|周报|週報|总结|總結"),
        .init("fitness test|walk test|progress", de: "Fitnesstest|Gehtest|Fortschritt|Fortschritte", es: "prueba de forma|progreso",
              fr: "test de forme|progrès|progression", it: "test di forma|progressi", pl: "test sprawności|postępy", pt: "teste de forma|progresso",
              ru: "тест физической формы|прогресс", zh: "体能测试|體能測試|进步|進步|进展|進展"),
        .init("training sensors|power meter|smart trainer|chest strap", de: "Trainingssensoren|Wattmesser|Leistungsmesser|Rollentrainer|Brustgurt",
              es: "sensores|potenciómetro|rodillo|banda pectoral", fr: "capteurs|capteur de puissance|home trainer|ceinture cardio",
              it: "sensori|misuratore di potenza|rullo|fascia toracica", pl: "czujniki|miernik mocy|trenażer|pas piersiowy",
              pt: "sensores|medidor de potência|rolo de treino|cinta peitoral", ru: "датчики|измеритель мощности|велостанок|нагрудный датчик",
              zh: "传感器|感測器|功率计|功率計|骑行台|訓練台|胸带|胸帶"),
        .init("nap|naps", de: "Nickerchen|Mittagsschlaf|Powernap", es: "siesta", fr: "sieste", it: "pisolino|sonnellino", pl: "drzemka", pt: "sesta|soneca",
              ru: "дневной сон|дремота", zh: "午睡|小睡"),
        .init("alarm|wake", de: "Wecker|Weckzeit|aufwachen|aufstehen", es: "despertador|alarma|despertar", fr: "réveil|alarme|se réveiller", it: "sveglia|svegliarsi",
              pl: "budzik|budzenie|pobudka", pt: "despertador|alarme|acordar", ru: "будильник|проснуться|подъём", zh: "闹钟|鬧鐘|起床|唤醒|喚醒"),

        // MARK: Food and drink
        .init("calories|kcal", de: "Kalorien|Kalorienverbrauch|Energieverbrauch", es: "calorías", fr: "calories", it: "calorie", pl: "kalorie", pt: "calorias", ru: "калории|ккал",
              zh: "卡路里|热量|熱量|大卡"),
        .init("food|nutrition|meal", de: "Essen|Ernährung|Mahlzeit|Lebensmittel|Eiweiß|Protein", es: "comida|alimentación|nutrición|proteína",
              fr: "nourriture|alimentation|repas|nutrition|protéines", it: "cibo|alimentazione|pasto|nutrizione|proteine", pl: "jedzenie|odżywianie|posiłek|białko",
              pt: "comida|alimentação|refeição|nutrição|proteína", ru: "еда|питание|приём пищи|белок", zh: "食物|饮食|飲食|营养|營養|蛋白质|蛋白質"),
        .init("diet|deficit|maintenance", de: "Diät|abnehmen|zunehmen|Kaloriendefizit|Defizit", es: "dieta|adelgazar|perder peso|déficit", fr: "régime|maigrir|perdre du poids|déficit",
              it: "dieta|dimagrire|perdere peso|deficit", pl: "dieta|odchudzanie|schudnąć|deficyt", pt: "dieta|emagrecer|perder peso|défice", ru: "диета|похудеть|похудение|дефицит",
              zh: "减肥|減肥|减重|減重|热量缺口|熱量缺口"),
        .init("water|hydration|drink", de: "Wasser|trinken|Getränk|Flüssigkeit", es: "agua|beber|hidratación|bebida", fr: "eau|boire|hydratation|boisson", it: "acqua|bere|idratazione|bevanda",
              pl: "woda|pić|nawodnienie|napój", pt: "água|beber|hidratação|bebida", ru: "вода|пить|напиток", zh: "喝水|饮水|飲水|水分|补水|補水"),
        .init("caffeine", de: "Koffein|Kaffee", es: "cafeína|café", fr: "caféine|café", it: "caffeina|caffè", pl: "kofeina|kawa", pt: "cafeína|café", ru: "кофеин|кофе", zh: "咖啡因|咖啡"),
        .init("alcohol", de: "Alkohol|Bier|Wein", es: "alcohol|cerveza|vino", fr: "alcool|bière|vin", it: "alcol|birra|vino", pl: "alkohol|piwo|wino", pt: "álcool|cerveja|vinho",
              ru: "алкоголь|пиво|вино", zh: "酒精|饮酒|飲酒|喝酒"),

        // MARK: Training
        .init("workouts|sessions|exercise|workout", de: "Trainingseinheiten|Workout|Sport|Übung|Aktivität|Einheiten", es: "entrenamientos|ejercicio|actividad|deporte",
              fr: "entraînements|séances|exercice|activité|sport", it: "allenamenti|esercizio|attività|sport", pl: "treningi|ćwiczenia|aktywność|sport", pt: "treinos|exercício|atividade|desporto",
              ru: "тренировки|упражнения|активность|спорт", zh: "锻炼|鍛鍊|运动|運動|训练记录|訓練紀錄"),
        .init("strength|lifting", de: "Krafttraining|Kraft|Hanteln|Fitnessstudio|Gewichte heben", es: "fuerza|pesas|gimnasio|musculación", fr: "musculation|force|haltères|salle de sport",
              it: "forza|pesi|palestra", pl: "siła|trening siłowy|siłownia|ciężary", pt: "força|musculação|ginásio|pesos", ru: "силовая|сила|тренажёрный зал|штанга",
              zh: "力量训练|力量訓練|举重|舉重|健身房|重训|重訓"),
        .init("muscles|soreness|fatigue", de: "Muskeln|Muskelkater|Muskelgruppen", es: "músculos|agujetas", fr: "muscles|courbatures", it: "muscoli|indolenzimento", pl: "mięśnie|zakwasy",
              pt: "músculos|dores musculares", ru: "мышцы|крепатура", zh: "肌肉|酸痛|痠痛"),
        .init("running|cardio|endurance", de: "Laufen|Joggen|Ausdauer|Lauftempo", es: "correr|carrera|resistencia|ritmo", fr: "course à pied|courir|endurance|allure",
              it: "corsa|correre|resistenza|passo", pl: "bieganie|bieg|wytrzymałość|tempo", pt: "corrida|correr|resistência", ru: "бег|бегать|выносливость|темп", zh: "跑步|耐力|有氧|配速"),
        .init("cardio|cycling|ride", de: "Radfahren|Fahrrad|Rad", es: "ciclismo|bicicleta|bici", fr: "vélo|cyclisme", it: "ciclismo|bicicletta|bici", pl: "rower|kolarstwo",
              pt: "ciclismo|bicicleta", ru: "велосипед|велоспорт", zh: "骑行|騎行|自行车|單車"),
        .init("training load|load", de: "Trainingsbelastung|Überlastung|Übertraining", es: "carga de entrenamiento|sobreentrenamiento", fr: "charge d'entraînement|surentraînement",
              it: "carico di allenamento|sovrallenamento", pl: "obciążenie treningowe|przetrenowanie", pt: "carga de treino|sobretreino", ru: "тренировочная нагрузка|перетренированность|нагрузка",
              zh: "训练负荷|訓練負荷|过度训练|過度訓練"),
        .init("rest timer", de: "Pausentimer|Satzpause|Pausenzeit", es: "temporizador de descanso", fr: "minuteur de repos", it: "timer di recupero", pl: "minutnik przerwy|przerwa",
              pt: "temporizador de descanso", ru: "таймер отдыха", zh: "休息计时|休息計時"),
        .init("race|competition|marathon|half marathon|triathlon", de: "Wettkampf|Rennen|Wettkämpfe|Marathon|Halbmarathon|Triathlon|Volkslauf",
              es: "carrera|competición|maratón|media maratón|triatlón", fr: "course|compétition|marathon|semi-marathon|triathlon",
              it: "gara|competizione|maratona|mezza maratona|triathlon", pl: "zawody|wyścig|maraton|półmaraton|triathlon",
              pt: "prova|corrida|competição|maratona|meia maratona|triatlo", ru: "забег|гонка|соревнование|старт|марафон|полумарафон|триатлон",
              zh: "比赛|比賽|赛事|賽事|马拉松|馬拉松|半马|半馬|铁人三项|鐵人三項"),
        .init("schedule|weekly goal|training plan", de: "Trainingsplan|Wochenplan", es: "plan de entrenamiento|plan semanal", fr: "plan d'entraînement|programme", it: "piano di allenamento|programma",
              pl: "plan treningowy", pt: "plano de treino|plano semanal", ru: "план тренировок|план на неделю", zh: "训练计划|訓練計畫|周计划|週計畫"),
        .init("goals|goal|target|milestone", de: "Ziele|Ziel|Etappe", es: "objetivos|metas|objetivo", fr: "objectifs|objectif", it: "obiettivi|traguardi|obiettivo", pl: "cele|cel",
              pt: "objetivos|metas|objetivo", ru: "цели|цель", zh: "目标|目標"),
        .init("steps|step count|daily steps", de: "Schritte|Schrittzähler|Schrittziel", es: "pasos|podómetro", fr: "podomètre|nombre de pas", it: "passi|contapassi", pl: "kroki|krokomierz",
              pt: "passos|podómetro", ru: "шаги|шагомер", zh: "步数|步數|计步|計步"),
        .init("charge|recovery", de: "Erholung|Regeneration", es: "recuperación", fr: "récupération", it: "recupero", pl: "regeneracja", pt: "recuperação", ru: "восстановление", zh: "恢复|恢復"),
        .init("effort", de: "Belastung|Anstrengung", es: "esfuerzo", fr: "effort", it: "sforzo", pl: "wysiłek", pt: "esforço", ru: "нагрузка|усилие", zh: "强度|強度|消耗"),

        // MARK: Notes, coach and looking back
        .init("journal|diary|habit|behaviour", de: "Tagebuch|Gewohnheiten|Notizen", es: "diario|hábitos", fr: "journal intime|habitudes", it: "diario|abitudini", pl: "dziennik|nawyki", pt: "diário|hábitos",
              ru: "дневник|привычки", zh: "日记|日記|日志|日誌|习惯|習慣"),
        .init("medication|supplement", de: "Medikamente|Tabletten|Nahrungsergänzung|Medizin", es: "medicamentos|medicación|suplementos", fr: "médicaments|traitement|compléments alimentaires",
              it: "farmaci|medicine|integratori", pl: "leki|suplementy|tabletki", pt: "medicamentos|medicação|suplementos", ru: "лекарства|таблетки|добавки", zh: "药物|藥物|吃药|吃藥|补剂|補劑"),
        .init("mood", de: "Stimmung|Laune", es: "estado de ánimo|humor", fr: "humeur", it: "umore", pl: "nastrój", pt: "humor|estado de espírito", ru: "настроение", zh: "心情|情绪|情緒"),
        .init("coach|chat", de: "Trainer|fragen|Assistent|KI", es: "entrenador|preguntar|asistente|ia", fr: "coach|demander|assistant|ia", it: "allenatore|chiedere|assistente|ia", pl: "trener|zapytaj|asystent",
              pt: "treinador|perguntar|assistente|ia", ru: "тренер|спросить|помощник|ии", zh: "教练|教練|提问|提問|助手"),
        .init("trends|history", de: "Verlauf|Entwicklung|Statistik", es: "tendencias|historial|estadísticas", fr: "tendances|historique|statistiques", it: "tendenze|cronologia|statistiche",
              pl: "trendy|historia|statystyki", pt: "tendências|histórico|estatísticas", ru: "тенденции|история|статистика", zh: "趋势|趨勢|历史|歷史|统计|統計"),
        .init("compare|correlation", de: "vergleichen|Vergleich|Zusammenhang", es: "comparar|comparación|correlación", fr: "comparer|comparaison|corrélation", it: "confrontare|confronto|correlazione",
              pl: "porównać|porównanie|korelacja", pt: "comparar|comparação|correlação", ru: "сравнить|сравнение|корреляция", zh: "比较|比較|对比|對比|相关性|相關性"),
        .init("inbox|messages|news", de: "Nachrichten|Posteingang|Neuigkeiten", es: "mensajes|bandeja de entrada|novedades", fr: "messages|boîte de réception|nouveautés", it: "messaggi|posta in arrivo|novità",
              pl: "wiadomości|skrzynka|nowości", pt: "mensagens|caixa de entrada|novidades", ru: "сообщения|входящие|новости", zh: "消息|讯息|訊息|收件箱|收件匣"),
        .init("photo|photos|picture", de: "Fotos|Bilder|Profilbild", es: "fotos|foto|imagen", fr: "photos|image", it: "foto|immagine", pl: "zdjęcia|zdjęcie", pt: "fotos|fotografia|imagem", ru: "фото|фотографии", zh: "照片|相片|头像|頭像"),

        // MARK: Strap, data and settings
        .init("strap", de: "Armband|Strap|Band", es: "pulsera|correa", fr: "bracelet", it: "bracciale|cinturino", pl: "opaska|pasek", pt: "pulseira|bracelete", ru: "браслет|ремешок", zh: "手环|手環|腕带|腕帶"),
        .init("bluetooth|pair|pairing|connection", de: "verbinden|Verbindung|koppeln|Kopplung", es: "conectar|conexión|emparejar", fr: "connecter|connexion|jumeler|appairer", it: "collegare|connessione|associare",
              pl: "połączyć|połączenie|parowanie", pt: "ligar|ligação|emparelhar", ru: "подключить|подключение|сопряжение|блютуз", zh: "蓝牙|藍牙|连接|連接|配对|配對"),
        .init("sync|sync now", de: "synchronisieren|Synchronisation|abgleichen", es: "sincronizar|sincronización", fr: "synchroniser|synchronisation", it: "sincronizzare|sincronizzazione",
              pl: "synchronizacja|synchronizuj", pt: "sincronizar|sincronização", ru: "синхронизация|синхронизировать", zh: "同步"),
        .init("battery|power saving", de: "Akku|Batterie|Strom sparen|Energiesparen", es: "batería|ahorro de energía", fr: "batterie|économie d'énergie", it: "batteria|risparmio energetico",
              pl: "bateria|oszczędzanie energii", pt: "bateria|poupança de energia", ru: "батарея|аккумулятор|заряд|энергосбережение", zh: "电池|電池|电量|電量|省电|省電"),
        .init("vibration|haptics|buzz|buzz the time", de: "Vibration|vibrieren|brummen", es: "vibración|vibrar", fr: "vibration|vibrer", it: "vibrazione|vibrare", pl: "wibracje|wibracja", pt: "vibração|vibrar",
              ru: "вибрация", zh: "振动|震动|震動"),
        .init("backup|restore", de: "Sicherung|sichern|Datensicherung|wiederherstellen", es: "copia de seguridad|restaurar", fr: "sauvegarde|sauvegarder|restaurer", it: "copia di sicurezza|ripristinare",
              pl: "kopia zapasowa|przywrócić", pt: "cópia de segurança|restaurar", ru: "резервная копия|восстановить", zh: "备份|備份|还原|還原"),
        .init("export", de: "exportieren|Daten ausgeben", es: "exportar", fr: "exporter", it: "esportare", pl: "eksport|eksportuj", pt: "exportar", ru: "экспорт", zh: "导出|匯出"),
        .init("import", de: "importieren|Daten übernehmen", es: "importar", fr: "importer", it: "importare", pl: "import|importuj", pt: "importar", ru: "импорт", zh: "导入|匯入"),
        .init("data sources|sources|storage|all sources", de: "Datenquellen|Quellen|Speicher|Speicherplatz", es: "fuentes de datos|almacenamiento", fr: "sources de données|stockage", it: "fonti dei dati|archiviazione",
              pl: "źródła danych|pamięć", pt: "fontes de dados|armazenamento", ru: "источники данных|хранилище|память", zh: "数据来源|資料來源|存储|儲存空間"),
        .init("notifications|reminders|alerts", de: "Benachrichtigungen|Mitteilungen|Erinnerungen|Erinnerung", es: "notificaciones|avisos|recordatorios", fr: "notifications|rappels|alertes",
              it: "notifiche|promemoria|avvisi", pl: "powiadomienia|przypomnienia", pt: "notificações|lembretes|avisos", ru: "уведомления|напоминания", zh: "通知|提醒"),
        .init("language", de: "Sprache|Deutsch", es: "idioma|español", fr: "langue|français", it: "lingua|italiano", pl: "język|polski", pt: "idioma|língua|português", ru: "язык|русский", zh: "语言|語言|中文"),
        .init("units|kilograms|pounds|metric|celsius", de: "Einheiten|Maßeinheiten|Kilogramm|Pfund", es: "unidades|kilogramos|libras", fr: "unités|kilogrammes|livres", it: "unità di misura|chilogrammi|libbre",
              pl: "jednostki|kilogramy|funty", pt: "unidades|quilogramas|libras", ru: "единицы|килограммы|фунты", zh: "单位|單位|公斤|磅"),
        .init("dark mode|theme|light mode", de: "Dunkelmodus|dunkel|Darstellung|Design|Farben", es: "modo oscuro|tema|colores|apariencia", fr: "mode sombre|thème|couleurs|apparence", it: "modalità scura|tema|colori|aspetto",
              pl: "tryb ciemny|motyw|kolory|wygląd", pt: "modo escuro|tema|cores|aparência", ru: "тёмная тема|тема|цвета|оформление", zh: "深色模式|主题|主題|颜色|顏色|外观|外觀"),
        .init("clock|24-hour|12-hour", de: "Uhrzeit|Zeitformat|Uhr", es: "reloj|formato de hora", fr: "horloge|format de l'heure", it: "orologio|formato dell'ora", pl: "zegar|format godziny", pt: "relógio|formato da hora",
              ru: "часы|формат времени", zh: "时钟|時鐘|时间格式|時間格式"),
        .init("profile|date of birth|sex", de: "Profil|Geburtsdatum|Geburtstag|Geschlecht", es: "perfil|fecha de nacimiento|sexo", fr: "profil|date de naissance|sexe", it: "profilo|data di nascita|sesso",
              pl: "profil|data urodzenia|płeć", pt: "perfil|data de nascimento|sexo", ru: "профиль|дата рождения|пол", zh: "个人资料|個人資料|生日|出生日期|性别|性別"),
        .init("preferences|options|configuration|settings", de: "Einstellungen|Optionen", es: "ajustes|configuración|opciones", fr: "réglages|paramètres|options", it: "impostazioni|opzioni", pl: "ustawienia|opcje",
              pt: "definições|configurações|opções", ru: "настройки|параметры", zh: "设置|設定|选项|選項"),
        .init("help|support|guides|how your scores work", de: "Hilfe|Anleitung|Unterstützung|erklärt", es: "ayuda|guía|soporte", fr: "aide|guide|assistance", it: "aiuto|guida|assistenza", pl: "pomoc|poradnik|wsparcie",
              pt: "ajuda|guia|apoio", ru: "помощь|справка|поддержка", zh: "帮助|幫助|说明|說明|支持|支援"),
        .init("bug|bug report|bugs|diagnostics", de: "Fehler|Fehlerbericht|Diagnose|Problem melden", es: "error|informe de error|diagnóstico", fr: "bogue|erreur|signaler un problème|diagnostic", it: "errore|segnalare un problema|diagnostica",
              pl: "błąd|zgłoś błąd|diagnostyka", pt: "erro|comunicar um erro|diagnóstico", ru: "ошибка|сообщить об ошибке|диагностика", zh: "错误|錯誤|故障|反馈|回報|诊断|診斷"),
        .init("version|update check|what's new", de: "Aktualisierung|Neuerungen|Versionsnummer", es: "versión|actualización|novedades", fr: "version|mise à jour|nouveautés", it: "versione|aggiornamento|novità",
              pl: "wersja|aktualizacja|nowości", pt: "versão|atualização|novidades", ru: "версия|обновление", zh: "版本|更新"),
        .init("donate", de: "spenden|Spende", es: "donar|donación", fr: "faire un don|don", it: "donare|donazione", pl: "wesprzyj|darowizna", pt: "doar|donativo", ru: "пожертвовать|донат", zh: "捐赠|捐贈|赞助|贊助"),
        .init("live", de: "Live-Puls|aktueller Puls|Puls jetzt", es: "en directo|pulso en vivo", fr: "en direct|pouls en direct", it: "in diretta|battito dal vivo", pl: "na żywo|tętno na żywo",
              pt: "em direto|pulso em direto", ru: "в реальном времени|пульс сейчас", zh: "实时心率|即時心率|实时|即時"),
    ]
}
