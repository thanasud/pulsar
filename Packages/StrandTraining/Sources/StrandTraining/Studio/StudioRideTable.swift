import Foundation

// MARK: - Training Studio: the rides, as data
//
// Adopted from Domestique (platypus45/domestique, Apache License 2.0, Copyright 2026 Domestique Contributors, commit
// 7c8d54f6e3dffc269b60267f9824981e61aadaff): 179 of its indoor workouts, chosen by the limits in `StudioRideKind`. The
// workouts Domestique imported from other projects were left out. CHANGED from the originals: the interval structure
// was rewritten from the workout files into one line each, warm-ups and cool-downs are plain easy riding, names,
// descriptions and texts were not taken. The file name stays as the source. The second table is NOOP's own work.
//
// One line per ride, `kind|source|structure`. Structure, separated by spaces: `W600` warm-up of 600 seconds,
// `S1200:90` one block at 90 percent of the power the rider can hold for a long time (critical power), `5x(300:92/180:55)`
// repeats, `C300` cool-down; `@60` after a share is the pedalling rate per minute.
//
// Analysis migration required: no. Plans are input.

enum StudioRideTable {
    static let adopted = """
        endurance|endurance_steady_65pct_30min|W300 S264:58 S264:63 S264:68 S264:71 S264:63 C180
        endurance|endurance_steady_60pct_45min|W600 S900:60 S900:60 C300
        endurance|intervals_steady_65pct_51min|W480 4x(300:65@85/300:65) C180
        endurance|tempo_steady_75pct_60min|W600 S2400:75 C600
        endurance|endurance_steady_74pct_75min|W900 S3000:74 C600
        endurance|endurance_steady_74pct_90min|W900 S3900:74 C600
        endurance|endurance_steady_74pct_110min|W900 S5100:74 C600
        endurance|z2_steady_68pct_120min|W600 S6000:68 C600
        endurance|endurance_steady_74pct_130min|W900 S6300:74 C600
        endurance|z2_steady_68pct_150min|W600 S7800:68 C600
        endurance|endurance_steady_74pct_170min|W900 S8700:74 C600
        endurance|z2_steady_68pct_180min|W600 S9600:68 C600
        endurance|endurance_steady_74pct_210min|W900 S11100:74 C600
        endurance|endurance_steady_74pct_240min|W900 S12900:74 C600
        tempo|tempo_1x21min_82pct_33min|W480 S1260:82 C240
        tempo|tempo_3x8min-2min_87pct_41min|W480 2x(480:87/120:50) S480:87 C300
        tempo|tempo_1x30min_82pct_43min|W480 S1800:82 C300
        tempo|tempo_intervals_4x5min-3min_85pct_45min|W480 4x(300:85/180:55) C300
        tempo|tempo_2x20min_80pct_51min|W480 S1200:80 S1200:80 C180
        tempo|tempo_intervals_5x5min-3min_85pct_53min|W480 5x(300:85/180:55) C300
        tempo|tempo_1x35min_84pct_55min|W720 S2100:84 C480
        tempo|tempo_1x43min_82pct_58min|W600 S2580:82 C300
        tempo|tempo_4x8min-4min_81pct_59min|W600 3x(480:81/240:65) S480:81 C300
        tempo|tempo_1x2885s_82pct_60min|W535 S2885:82 C180
        tempo|tempo_4x5min-5min_85pct_65min|W900 4x(300:85/300:50) C600
        tempo|tempo_intervals_3x15min-3min_85pct_67min|W480 3x(900:85/180:55) C300
        tempo|tempo_intervals_5x8min-3min_85pct_68min|W480 5x(480:85/180:55) C300
        tempo|tempo_1x50min_84pct_70min|W720 S3000:84 C480
        tempo|tempo_1x57min_82pct_70min|W600 S3420:82 C180
        tempo|tempo_1x60min_84pct_80min|W720 S3600:84 C480
        tempo|tempo_3x16min-5min_81pct_83min|W600 2x(960:81@70/300:65) S960:81@70 C900
        tempo|tempo_1x73min_82pct_86min|W600 S4380:82 C180
        tempo|tempo_1x35min_81pct_90min|W900 S900:75 S2100:81 S900:75 C600
        tempo|tempo_1x70min_84pct_90min|W720 S4200:84 C480
        tempo|tempo_3x20min-10min_80pct_100min|W600 2x(1200:80/600:50) S1200:80 C600
        tempo|tempo_1x80min_84pct_100min|W720 S4800:84 C480
        tempo|tempo_2x17min-5min_85pct_105min|W900 S1080:75 2x(1020:85/300:50) S1080:75 C600
        tempo|tempo_1x90min_84pct_110min|W720 S5400:84 C480
        sweetSpot|sweet_spot_3x8min_90pct_39min|W480 S480:90 S240:65 S480:90 S480:90 C180
        sweetSpot|sweet_spot_1x30min_90pct_43min|W480 S1800:90 C300
        sweetSpot|sweet_spot_3x7min-3min_90pct_45min|W480 S120:70 3x(420:90/180:55) C300
        sweetSpot|sweet_spot_3x8min-4min_90pct_50min|W510 3x(480:90/240:55) C330
        sweetSpot|sweet_spot_3x9min-3min_92pct_51min|W600 3x(540:92/180:55) C300
        sweetSpot|threshold_4x5min-3min_90pct_52min|W600 4x(300:90@80/180:55) C600
        sweetSpot|sweet_spot_2x15min-5min_90pct_53min|W480 2x(900:90/300:55) C300
        sweetSpot|sweet_spot_4x8min-3min_90pct_57min|W480 4x(480:90/180:55) C300
        sweetSpot|sweet_spot_2x18min-4min_90pct_57min|W480 2x(1080:90/240:55) C300
        sweetSpot|sweet_spot_3x8min-8min_90pct_60min|W600 2x(480:90/480:55) S480:90 C600
        sweetSpot|sweet_spot_2x20min-3min_90pct_60min|W510 2x(1200:90/180:55) C330
        sweetSpot|sweet_spot_4x8min-5min_90pct_65min|W480 4x(480:90/300:55) C300
        sweetSpot|sweet_spot_3x12min-5min_90pct_65min|W510 3x(720:90/300:55) C330
        sweetSpot|sweet_spot_3x15min-3min_90pct_67min|W480 3x(900:90/180:55) C300
        sweetSpot|sweet_spot_5x8min-4min_90pct_73min|W480 5x(480:90/240:55) C300
        sweetSpot|sweet_spot_2x25min-5min_90pct_73min|W480 2x(1500:90/300:55) C300
        sweetSpot|sweet_spot_5x5min-5min_89pct_75min|W900 5x(300:89/300:50) C600
        sweetSpot|sweet_spot_3x8min-7min_90pct_75min|W600 3x(480:90/420:55) S600:90 C600
        sweetSpot|sweet_spot_2x20min-5min_88pct_80min|W600 S300:68 2x(1200:88/300:50) C900
        sweetSpot|sweet_spot_3x18min-4min_90pct_80min|W510 3x(1080:90/240:55) C330
        sweetSpot|sweet_spot_4x12min-5min_90pct_81min|W480 4x(720:90/300:55) C300
        sweetSpot|sweet_spot_2x30min-5min_90pct_83min|W480 2x(1800:90/300:55) C300
        sweetSpot|tempo_2x10min_88pct_85min|W1200 S1800:73 S300:52 S600:88 S600:88 C600
        sweetSpot|sweet_spot_3x15min-10min_90pct_85min|W600 2x(900:90/600:55) S900:90 C600
        sweetSpot|sweetspot_3x20min-5min_92pct_95min|W600 3x(1200:92/300:66) C600
        sweetSpot|sweet_spot_5x10min-5min_90pct_100min|W900 5x(600:90/300:55) C600
        sweetSpot|sweet_spot_2x17min-5min_89pct_105min|W900 2x(1020:89/300:50) S2160:65 C600
        sweetSpot|sweetspot_3x20min-5min_92pct_105min|W900 3x(1200:92/300:65) C900
        threshold|threshold_4x4min-2min_100pct_39min|W600 4x(240:100/120:55) C300
        threshold|threshold_2x11min-3min_100pct_43min|W600 2x(660:100/180:55) C300
        threshold|threshold_3x6min-4min_97pct_45min|W600 3x(360:97/240:55) C300
        threshold|threshold_3x8min-2min_100pct_45min|W600 3x(480:100/120:55) C300
        threshold|threshold_4x5min-3min_100pct_47min|W600 4x(300:100/180:55) C300
        threshold|threshold_3x9min-3min_97pct_51min|W600 3x(540:97/180:55) C300
        threshold|threshold_3x10min-3min_95pct_54min|W600 3x(600:95/180:55) C300
        threshold|threshold_4x6min-4min_97pct_55min|W600 4x(360:97/240:55) C300
        threshold|threshold_4x8min-3min_95pct_59min|W600 4x(480:95/180:55) C300
        threshold|threshold_2x18min-4min_97pct_59min|W600 2x(1080:97/240:55) C300
        threshold|threshold_2x20min-3min_95pct_62min|W630 2x(1200:95/180:55) C330
        threshold|threshold_5x6min-4min_97pct_65min|W600 5x(360:97/240:55) C300
        threshold|threshold_4x8min-5min_95pct_67min|W600 4x(480:95/300:55) C300
        threshold|threshold_3x12min-5min_95pct_67min|W630 3x(720:95/300:55) C330
        threshold|threshold_3x15min-3min_95pct_69min|W600 3x(900:95/180:55) C300
        threshold|threshold_5x4min-5min_101pct_70min|W900 5x(240:101/300:50) C600
        threshold|threshold_5x8min-3min_95pct_70min|W600 5x(480:95/180:55) C300
        threshold|threshold_2x25min-3min_95pct_72min|W630 2x(1500:95/180:55) C330
        threshold|threshold_3x15min-5min_95pct_75min|W600 3x(900:95/300:55) C300
        threshold|threshold_4x12min-3min_95pct_75min|W600 4x(720:95/180:55) C300
        threshold|threshold_5x8min-5min_95pct_80min|W600 5x(480:95/300:55) C300
        threshold|threshold_5x10min-3min_95pct_80min|W600 5x(600:95/180:55) C300
        threshold|threshold_6x6min-5min_95pct_82min|W630 6x(360:95/300:55) C330
        threshold|threshold_3x18min-4min_97pct_82min|W630 3x(1080:97/240:55) C330
        threshold|threshold_2x30min-3min_95pct_82min|W630 2x(1800:95/180:55) C330
        threshold|threshold_6x8min-4min_97pct_87min|W600 6x(480:97/240:55) C300
        threshold|threshold_5x10min-5min_95pct_100min|W900 5x(600:95/300:55) C600
        threshold|threshold_3x20min-5min_95pct_100min_v2|W900 3x(1200:95/300:55) C600
        overUnder|tempo_2x3x2min_89pct_30min|W480 3x(120:89@90/30:105) S180:50@85 3x(120:89@90/30:105) C240
        overUnder|over_under_6x132s_83pct_31min|W528 S132:83 5x(60:110/132:83) S60:110 C180
        overUnder|over_under_7x108s_88pct_31min|W504 S108:88 6x(60:110/108:88) S60:110 C180
        overUnder|over_under_7x2min_85pct_32min|W480 S120:85 6x(60:110/120:85) S60:110 C180
        overUnder|over_under_8x90s_90pct_35min|W600 8x(90:90/60:105) C300
        overUnder|threshold_2x3x2min_105pct_36min|W600 3x(120:105/60:90) S180:51 3x(120:105/60:91) C300
        overUnder|over_under_12x90s_90pct_42min|W600 12x(90:90/45:105) C300
        overUnder|over_under_9x2min_90pct_42min|W600 9x(120:90/60:105) C300
        overUnder|over_under_10x2min_90pct_43min|W630 10x(120:90/45:105) C300
        overUnder|over_under_3x3x2min_93pct_44min|W630 3x(120:93@90/30:108) S180:55@85 3x(120:93@90/30:108) S180:55@85 3x(120:93@90/30:108) C300
        overUnder|over_under_10x2min_85pct_45min|W480 S120:70 S120:85 9x(60:110/120:85) S60:110 C300
        overUnder|over_under_2x4x3min_89pct_46min|W600 4x(180:89@90/30:105) S180:50@85 4x(180:89@90/30:105) C300
        overUnder|over_under_11x108s_88pct_46min|W612 S108:88 10x(60:110/108:88) S60:110 C300
        overUnder|over_under_9x150s_90pct_47min|W600 9x(150:90/60:110) C330
        overUnder|vo2max_10x132s_83pct_47min|W600 S132:83 9x(60:110/132:83) S60:110 C300
        overUnder|over_under_12x2min_90pct_52min|W630 12x(120:90/60:105) C330
        overUnder|over_under_3x2x4min_95pct_53min|W600 2x(240:95@90/60:110) S240:55 2x(240:95@90/60:110) S240:55 2x(240:95@90/60:110) C300
        overUnder|sweetspot_5x5min_88pct_57min|W900 5x(20:100/300:88) C900
        overUnder|threshold_10x2min_100pct_60min|W600 S300:85@85 S300:90@90 10x(120:100/60:85) C600
        overUnder|over_under_2x5x3min_90pct_80min|W900 5x(180:90@75/30:110) S900:60@85 5x(180:90@75/30:110) C900
        longIntervals|anaerobic_5x2min-1min_117pct_30min|W600 5x(120:117/60:55) C300
        longIntervals|vo2_4x162s-2min_118pct_32min|W612 4x(162:118/120:55) C180
        longIntervals|anaerobic_4x3min-2min_120pct_35min|W600 4x(180:120/120:55) C300
        longIntervals|vo2_6x2min-2min_115pct_39min|W600 6x(120:115/120:55) C300
        longIntervals|vo2_4x210s-150s_112pct_39min|W600 4x(210:112/150:55) C300
        longIntervals|vo2_4x4min-2min_110pct_39min|W600 4x(240:110/120:55) C300
        longIntervals|vo2_4x4min-3min_108pct_43min|W600 4x(240:108/180:55) C300
        longIntervals|vo2_6x3min-2min_110pct_43min|W600 5x(180:110/120:55) S180:110 C300
        longIntervals|vo2max_5x3min-3min_115pct_45min|W600 5x(180:115/180:55) C300
        longIntervals|vo2max_4x5min-150s_108pct_45min|W600 4x(300:108/150:50) C300
        longIntervals|vo2max_6x2min-3min_110pct_47min|W900 5x(120:110@50/180:55) S120:110@50 C300
        longIntervals|vo2max_8x2min-2min_110pct_47min|W600 8x(120:110/120:55) C300
        longIntervals|vo2max_8x2min-150s_115pct_52min|W630 8x(120:115/150:55) C330
        longIntervals|vo2max_6x3min-3min_115pct_52min|W630 6x(180:115/180:55) C330
        longIntervals|vo2max_5x5min-150s_108pct_53min|W630 5x(300:108/150:50) C300
        longIntervals|vo2max_5x4min-4min_110pct_55min|W600 5x(240:110/240:55) C300
        longIntervals|vo2max_7x3min-3min_112pct_57min|W600 7x(180:112/180:55) C300
        longIntervals|anaerobic_5x2min-4min_120pct_60min|W1140 4x(120:120/240:60) S120:120 C900
        longIntervals|vo2max_10x2min-2min_113pct_60min|W600 10x(120:113/120:47) C600
        longIntervals|vo2max_5x5min-4min_110pct_60min|W600 5x(300:110/240:55) C300
        longIntervals|vo2max_4x4min-3min_115pct_63min|W600 S600:68 4x(240:115/180:55) C900
        longIntervals|vo2max_6x4min-4min_110pct_63min|W600 6x(240:110/240:55) C300
        longIntervals|vo2max_5x5min-5min_110pct_65min|W600 5x(300:110/300:55) C300
        longIntervals|vo2max_5x4min-3min_115pct_70min|W600 S600:68 5x(240:115/180:55) C900
        longIntervals|vo2max_3x5x2min-2min_112pct_90min|W720 5x(120:112/120:50) S300:50 5x(120:112/120:50) S300:50 5x(120:112/120:50) C480
        longIntervals|vo2max_4x5min-5min_110pct_120min|W1200 4x(300:110/300:50) S2700:65 C900
        shortIntervals|vo2max_12x30s-30s_115pct_30min|W660 12x(30:115/30:50) C420
        shortIntervals|vo2_short_2x8x30s-15s_125pct_33min|W600 8x(30:125@100/15:62) S180:62@90 8x(30:125@100/15:62) C480
        shortIntervals|vo2_short_2x10x30s-15s_130pct_36min|W600 10x(30:130@100/15:65) S180:65@90 10x(30:130@100/15:65) C480
        shortIntervals|vo2_short_2x12x30s-15s_116pct_39min|W600 12x(30:116@100/15:58) S180:58@90 12x(30:116@100/15:58) C480
        shortIntervals|vo2_short_2x13x30s-15s_113pct_40min|W600 13x(30:113@100/15:56) S180:56@90 13x(30:113@100/15:56) C480
        shortIntervals|vo2_short_8x45s-45s_120pct_44min|W600 S120:50 10x(30:120/30:40) S300:50 8x(45:120/45:40) C300
        shortIntervals|vo2_short_2x13x30s-15s_115pct_44min|W720 S120:55 13x(30:115/15:50) S180:55 13x(30:115/15:50) C480
        shortIntervals|vo2_short_3x8x40s-20s_115pct_45min|W600 8x(40:115/20:50) S180:50 8x(40:115/20:50) S180:50 8x(40:115/20:50) C300
        shortIntervals|vo2_short_3x10x30s-15s_125pct_48min|W720 10x(30:125@100/15:62) S180:62@90 10x(30:125@100/15:62) S180:62@90 10x(30:125@100/15:62) C480
        shortIntervals|vo2max_3x4x1min-1min_112pct_49min|W600 4x(60:112/60:50) S300:50 4x(60:112/60:50) S300:50 4x(60:112/60:50) C300
        shortIntervals|vo2_short_3x11x30s-15s_120pct_51min|W720 11x(30:120@100/15:60) S180:60@90 11x(30:120@100/15:60) S180:60@90 11x(30:120@100/15:60) C480
        shortIntervals|vo2_short_3x13x30s-15s_118pct_52min|W645 13x(30:118/15:50) S180:50 13x(30:118/15:50) S180:50 13x(30:118/15:50) C360
        shortIntervals|vo2_short_2x10x30s-30s_130pct_55min_v2|W900 10x(30:130/30:70) S600:50 10x(30:130/30:70) C600
        shortIntervals|vo2max_3x5x1min-1min_115pct_55min|W600 5x(60:115/60:50) S300:50 5x(60:115/60:50) S300:50 5x(60:115/60:50) C300
        shortIntervals|neuromuscular_3x20x15s-15s_110pct_60min_v2|W600 20x(15:110/15:50) S300:60 20x(15:110/15:50) S300:60 20x(15:110/15:50) C600
        shortIntervals|vo2_short_3x10x40s-20s_120pct_60min|W600 12x(40:120/20:55) S300:66 12x(40:120/20:55) S300:66 6x(40:120/20:55) C600
        hardRepeats|anaerobic_6x30s-2min_150pct_31min|W600 6x(30:150/120:50) C360
        hardRepeats|anaerobic_8x45s-135s_135pct_39min|W600 8x(45:135/135:50) C300
        hardRepeats|anaerobic_6x30s-4min_150pct_42min|W600 6x(30:150/240:45) C300
        hardRepeats|sprints_16x27s-90s_153pct_47min|W648 16x(27:153/90:55) C300
        hardRepeats|anaerobic_2x5x1min_140pct_51min|W600 4x(60:140/120:55) S60:140 S600:50 4x(60:140/120:55) S60:140 C300
        hardRepeats|anaerobic_2x90s-3min_150pct_59min|W900 S300:72 2x(90:150/180:50) S900:75 C900
        hardRepeats|anaerobic_16x30s-150s_125pct_78min|W1200 16x(30:125@105/150:50) C600
        hardRepeats|anaerobic_12x30s-5min_140pct_90min|W900 12x(30:140/300:75) C540
        sprints|sprints_8x6s-3min_180pct_40min|W600 8x(6:180/180:50) C300
        sprints|neuromuscular_12x15s-105s_200pct_39min|W600 12x(15:200/105:50) C300
        sprints|sprints_6x10s-5min_165pct_46min|W600 6x(10:165/300:50) C300
        sprints|neuromuscular_8x20s-220s_200pct_47min|W600 8x(20:200/220:50) C300
        sprints|sprints_10x12s-210s_230pct_52min|W600 10x(12:230/210:50) C300
        sprints|sprints_10x8s-4min_165pct_56min|W600 10x(8:165/240:50) C300
        sprints|neuromuscular_20x15s-270s_150pct_120min|W600 20x(15:150/270:65) C900
        sprints|neuromuscular_10x10s-770s_200pct_150min|W600 10x(10:200/770:70) C600
        lateEfforts|tempo_1x30min_82pct_100min|W600 S2400:70 S600:40 S1800:82 C600
        lateEfforts|tempo_1x20min_88pct_105min|W900 S300:40 S1800:52 S1500:73 S1200:88 C600
        lateEfforts|endurance_8x1min-1min_85pct_120min|W900 S4740:70 8x(60:85/60:62) C600
        lateEfforts|endurance_8x1min-1min_85pct_150min|W900 S6540:70 8x(60:85/60:62) C600
        lateEfforts|sweet_spot_1x30min_88pct_150min|W600 S6000:68 S1800:88 C600
        fastLegs|tempo_20x1min-1min_80pct_60min|W600 20x(60:80@110/60:50) C600
        fastLegs|tempo_20x1min_87pct_80min|W600 10x(60:72@105/60:72) S1200:87 10x(60:87@105/60:87) C600
        """

    /// Written for NOOP in the same limits: hard blocks at the end of a long ride, a slow heavy gear, a light fast one.
    static let own = """
        lateEfforts|own_90_2x8min_90pct|W600 S3000:66 2x(480:90/240:55) C360
        lateEfforts|own_120_2x12min_90pct|W600 S4500:66 2x(720:90/300:55) C600
        lateEfforts|own_135_3x10min_92pct|W600 S4800:66 3x(600:92/300:55) C600
        lateEfforts|own_150_3x12min_90pct|W600 S5400:66 3x(720:90/300:55) C600
        lateEfforts|own_180_2x20min_90pct|W600 S7200:66 2x(1200:90/300:55) C600
        lateEfforts|own_210_3x15min_90pct|W600 S8400:66 3x(900:90/300:55) C600
        lateEfforts|own_240_2x20min_90pct|W600 S10500:66 2x(1200:90/300:55) C900
        heavyGear|own_45_4x4min_85pct_60rpm|W600 4x(240:85@60/180:55) C420
        heavyGear|own_55_4x5min_85pct_60rpm|W720 4x(300:85@60/240:55) C420
        heavyGear|own_60_5x5min_88pct_60rpm|W600 5x(300:88@60/240:55) C300
        heavyGear|own_70_4x8min_85pct_60rpm|W720 4x(480:85@60/240:55) C600
        heavyGear|own_80_5x8min_85pct_55rpm|W600 5x(480:85@55/240:55) C600
        heavyGear|own_90_6x8min_85pct_60rpm|W600 6x(480:85@60/240:55) C480
        fastLegs|own_30_6x1min_105rpm|W600 6x(60:68@105/60:62) C480
        fastLegs|own_40_8x1min_105rpm|W600 8x(60:68@105/60:62) S240:65 C600
        fastLegs|own_45_10x1min_105rpm|W600 10x(60:68@105/60:62) S300:65 C600
        fastLegs|own_55_10x1min_110rpm|W600 S600:66 10x(60:68@110/60:62) C900
        fastLegs|own_70_12x1min_110rpm|W600 S1500:66 12x(60:68@110/60:62) C660
        fastLegs|own_90_12x2min_105rpm|W600 S1500:66 12x(120:68@105/60:62) C1140
        """
}
