//+------------------------------------------------------------------+
//|                              DEZZY_MarketIntelligence_v5.mq5     |
//|  v5 converts the engine into a live Expert Advisor: same         |
//|  analysis + dashboard + chart drawing as v4, now wired to a      |
//|  CTrade execution layer gated by the composite confidence score. |
//|  EnableTrading defaults to FALSE -- flip it on only after you've |
//|  watched the signals on a demo account and are happy with them.  |
//|                                                                    |
//|  v4 scope carried over: Head & Shoulders / Inverse H&S, Wedges,  |
//|  Channels.                                                         |
//|  v3 scope carried over: Candlestick Pattern Engine (context-      |
//|  resolved Hammer/Hanging Man, Shooting Star/Inverted Hammer,       |
//|  Engulfing, Harami, Marubozu, Inside Bar, Morning/Evening Star).   |
//|  v2 scope carried over: Flags, Triangles, Double Top/Bottom.      |
//|  v1 scope carried over: Market Phase, Liquidity Sweep,            |
//|  Premium/Discount, S/R Strength, Session Engine, chart zone        |
//|  plotting.                                                         |
//|                                                                    |
//|  NOTE ON PROBABILITIES: confidence/probability values are rule-   |
//|  confirmation heuristics, not fitted statistics. Backtest before  |
//|  trusting the numbers -- and definitely before trusting them      |
//|  with real money.                                                  |
//+------------------------------------------------------------------+
#property copyright "DEZZY"
#include <Trade/Trade.mqh>
CTrade trade;

input group "=== Trade Execution (v5) ==="
input bool   EnableTrading            = false; // safety default -- flip on only after demo testing
input ulong  MagicNumber               = 20260721;
input int    MinCompositeScoreToTrade  = 70;    // out of 100; below this, no new trades
input int    MaxConcurrentPositions    = 1;
input double MaxSpreadPoints           = 20;
input int    SlippagePoints            = 10;
input bool   ExitOnBiasFlip            = true;  // close a position if composite bias reverses straight to the opposite direction
input bool   ExitOnBiasNeutral         = true;  // hold while bias keeps agreeing with the position; close once it fades to NEUTRAL. A fresh entry then requires a newly-confirmed direction via the normal entry gates (MinCompositeScoreToTrade + non-NEUTRAL bias).
input bool   VerboseTradeLog           = true;  // print the reason for every skipped/executed trade to Experts log

input group "--- Diagnostics (v5) ---"
input bool   EnableDiagnosticLog = true;                       // log every processed bar's composite breakdown + gate states to CSV, regardless of EnableTrading
input string DiagnosticLogFile   = "DEZZY_Diagnostics.csv";    // written to <terminal data folder>\MQL5\Files\

input group "--- Lot Sizing (v5) ---"
input int    LotSizingMode      = 1;  // 0=Fixed 1=Risk% of Balance 2=Risk% of Equity 3=Volatility-Scaled (ATR-decoupled risk)
input double FixedLotSize       = 0.10;
input double RiskPercentPerTrade = 1.0;

input group "--- Stops / Targets (v5) ---"
input double SL_ATRmult         = 1.5;  // stop loss = this * ATR from entry
input double TP_RRmultiple      = 3.0;  // take-profit = SL distance * this (3:1 target)
input bool   UseZoneBasedTP     = false; // if true, an opposing S/R zone ahead overrides the fixed RR target above -- leave false to keep every trade at the 3:1 target

input group "--- Trailing Stop (v5) ---"
input bool   EnableTrailingStop = true;
input double TrailStart_ATRmult = 1.0;  // start trailing once profit exceeds this*ATR
input double TrailStep_ATRmult  = 0.5;  // trail distance kept behind price

//--- Swing / Zone Detection
input group "=== Zone Detection ==="
input int    FractalPeriod        = 5;      // bars each side to confirm a fractal pivot
input int    ZoneLookbackBars     = 300;     // bars scanned for S/R zones
input double ZoneToleranceATRmult = 0.15;    // touch tolerance = this * ATR
input int    MaxZones             = 60;      // safety cap on stored zones

input group "=== Market Phase ==="
input int    ATRPeriod            = 14;
input int    RangeLookback        = 50;      // bars for volatility-contraction baseline
input double TightRangeRatio      = 0.70;    // current ATR < ratio*avgATR => "tight"
input int    PhaseLookback        = 100;     // bars to judge trend displacement
input double TrendDisplacementATR = 2.0;     // net move > this*ATR => "extended" trend

input group "=== Liquidity Sweep ==="
input int    SweepSwingLookback   = 20;
input double SweepWickATRmult     = 0.50;    // wick beyond swing by this*ATR = sweep
input int    SweepConfirmBars     = 2;       // must close back inside within N bars

input group "=== Premium / Discount ==="
input int    PD_SwingLookback     = 100;

input group "=== Sessions (GMT) ==="
input int    BrokerGMTOffsetHrs   = 0;       // hours broker server time is ahead of GMT
input int    AsianStartGMT        = 0;
input int    AsianEndGMT          = 7;
input int    LondonStartGMT       = 7;
input int    LondonEndGMT         = 12;
input int    NYStartGMT           = 12;
input int    NYEndGMT             = 16;

input group "--- Session Trade Toggles ---"
input bool   TradeAsianSession    = true;   // only NY + Asian trade by default
input bool   TradeLondonSession   = false;
input bool   TradeNYSession       = true;
input bool   TradeOverlapSession  = false;  // London/NY overlap -- still includes London hours

input group "=== Momentum / Volume ==="
input int    RSIPeriod            = 14;
input int    VolMAPeriod          = 20;

input group "=== Higher TF Confluence ==="
input bool   UseHigherTFConfluence = true;
input ENUM_TIMEFRAMES ConfluenceTF = PERIOD_H4;
input int    ConfluenceBars        = 80;

input group "=== Chart Zone Plotting ==="
input bool   ShowZonesOnChart     = true;
input int    MinLabelStrengthScore = 40;   // only plot zones scoring >= this (40 = Medium+)
input int    MaxZonesToPlot        = 12;   // cap drawn zones to avoid chart clutter

input group "=== Breakout Pattern Engine (v2) ==="
input double BreakoutMinCloseATR      = 0.10;  // close must clear level by this*ATR (rejects wick-only)
input double BreakoutVolumeMult       = 1.20;  // breakout bar volume must exceed avgVol * this
input double BreakoutATRExpansionMult = 1.10;  // breakout bar ATR must exceed avgATR * this

input group "--- Flags ---"
input int    FlagImpulseLookback  = 15;    // bars making up the impulse leg
input int    FlagPullbackLookback = 8;     // bars making up the pullback/consolidation
input double FlagMinImpulseATR    = 2.5;   // impulse displacement must exceed this*ATR
input double FlagMaxRetracement   = 0.50;  // pullback range / impulse size must stay under this

input group "--- Triangles ---"
input int    TriangleLookback         = 60;
input int    TriangleFractalPeriod    = 3;
input int    TriangleMinSwingsPerSide = 2;
input double TriangleFlatSlopeATR     = 0.02; // |slope| below this*ATR per bar = "flat"

input group "--- Double Top / Bottom ---"
input int    DoublePatternLookback   = 80;
input int    DoubleMinSeparationBars = 10;
input double DoubleToleranceATRmult  = 0.35; // how close the two peaks/troughs must match

input group "--- Head & Shoulders (v4) ---"
input int    HSLookback              = 80;
input double HSShoulderToleranceATRmult = 0.50; // shoulders must match within this*ATR

input group "--- Wedges (v4) ---"
input int    WedgeLookback = 50;

input group "--- Channels (v4) ---"
input int    ChannelLookback = 60;

input group "=== Candlestick Pattern Engine (v3) ==="
input double DojiBodyRatio             = 0.10; // body <= this * range => doji
input double HammerWickMult            = 2.0;  // dominant wick >= this * body
input double HammerOppWickRatio        = 0.30; // opposite wick <= this * body
input double MarubozuBodyRatio         = 0.80; // body >= this * range => marubozu
input double StarMinBodyATRmult        = 0.50; // star pattern's first bar body must exceed this*ATR (filters noise)
input double CandleZoneProximityATRmult= 1.00; // "near a zone" if within this*ATR of the nearest S/R zone

input group "=== Dashboard ==="
input int    PanelX          = 15;
input int    PanelY          = 25;
input int    PanelWidth      = 340;
input int    PanelFontSize   = 9;
input color  PanelTextColor  = clrWhite;
input color  PanelBGColor    = clrDarkSlateGray;
input color  PanelBorderColor= clrSilver;

//--- handles
int hATR, hRSI;

//--- zone struct (v1: single-TF zones + higher-TF confluence flag)
struct SRZone
  {
   double   price;
   int      touches;
   datetime firstTouch;
   datetime lastTouch;
   bool     isResistance;
   bool     higherTFConfluence;
   int      score;        // 0..100 relative strength
   string   label;        // WEAK / MEDIUM / STRONG / SUPER STRONG
  };

SRZone zones[];
int    zoneCount = 0;

//--- breakout pattern result (v2)
struct PatternResult
  {
   string   name;         // e.g. "BULL FLAG", "ASCENDING TRIANGLE", "DOUBLE TOP"
   string   bias;         // BUY WATCH / SELL WATCH
   int      confidence;
   bool     confirmed;    // breakout validated this bar
   double   level;        // key level tested for the breakout (for chart plotting)
   datetime refTimeA;      // first reference point (for chart plotting)
   double   refPriceA;
   datetime refTimeB;      // second reference point (for chart plotting)
   double   refPriceB;
  };

//--- candlestick pattern result (v3)
struct CandleResult
  {
   string   patternName;   // e.g. "HAMMER", "BULLISH ENGULFING", "DOJI", "NONE"
   string   direction;     // BUY WATCH / SELL WATCH / NEUTRAL (resolved after context)
   string   context;       // human-readable context read
   int      confidence;
   datetime barTime;
   double   barHigh, barLow, barOpen, barClose;
  };

datetime lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   hATR = iATR(_Symbol, _Period, ATRPeriod);
   hRSI = iRSI(_Symbol, _Period, RSIPeriod, PRICE_CLOSE);

   if(hATR == INVALID_HANDLE || hRSI == INVALID_HANDLE)
     {
      Print("DEZZY_MarketIntelligence_v5: failed to create indicator handles");
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      Print("DEZZY_MI_v5 WARNING: Algo/AutoTrading looks disabled at the terminal level -- click the AutoTrading button in the toolbar.");
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
      Print("DEZZY_MI_v5 WARNING: 'Allow Algo Trading' is not enabled for this EA -- check the Common tab when attaching it, or the Algo Trading checkbox.");
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))
      Print("DEZZY_MI_v5 WARNING: this account does not currently allow trading (read-only / investor mode / trading disabled by broker).");
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
      Print("DEZZY_MI_v5 WARNING: Expert Advisor trading is not allowed on this account.");

   CreatePanel();

   if(!EnableTrading)
      Print("DEZZY_MarketIntelligence_v5: EnableTrading is FALSE -- running in signal-only / dashboard mode.");

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectDelete(0, "DEZZY_MI_BG");
   ObjectDelete(0, "DEZZY_MI_TXT");
   ObjectDelete(0, "DEZZY_MI_Header");
   ObjectDelete(0, "DEZZY_Legend");
   ObjectDelete(0, "DEZZY_MI_ScoreBG");
   ObjectDelete(0, "DEZZY_MI_ScoreFill");
   ObjectsDeleteAll(0, "DEZZY_MI_Row_");
   ObjectsDeleteAll(0, "DEZZY_Zone_");
   ObjectsDeleteAll(0, "DEZZY_Pattern_");
   ObjectsDeleteAll(0, "DEZZY_Candle_");
   ObjectsDeleteAll(0, "DEZZY_Channel_");
   IndicatorRelease(hATR);
   IndicatorRelease(hRSI);
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   if(Bars(_Symbol, _Period) < ZoneLookbackBars + FractalPeriod * 2 + 5)
      return;

   datetime curBarTime = iTime(_Symbol, _Period, 0);
   if(curBarTime == lastBarTime)
      return; // run the full analysis + trade logic once per new bar, not every tick
   lastBarTime = curBarTime;

   BuildZones();
   DrawZonesOnChart();

   string phaseLabel, phaseBias;
   int    phaseConfidence;
   DetectMarketPhase(phaseLabel, phaseBias, phaseConfidence);

   bool   sweepDetected; string sweepDir; int sweepConfidence;
   DetectLiquiditySweep(sweepDetected, sweepDir, sweepConfidence);

   string pdZone; string pdStrength; int pdProbability;
   double pdSwingHigh, pdSwingLow, pdEq;
   CalcPremiumDiscount(pdZone, pdStrength, pdProbability, pdSwingHigh, pdSwingLow, pdEq);

   string sessionName; string sessionVol; int sessionQuality; bool sessionTradeOK;
   GetSessionInfo(sessionName, sessionVol, sessionQuality, sessionTradeOK);

   string nearestZoneTxt = "";
   int    nearestZoneScore = 0;
   string nearestZoneLabel = "NONE";
   double nearestZonePrice = 0, nearestZoneDist = DBL_MAX;
   GetNearestZoneInfo(nearestZoneTxt, nearestZoneScore, nearestZoneLabel, nearestZonePrice, nearestZoneDist);

   PatternResult pattern;
   string channelType; int channelPct;
   datetime chTStart, chTEnd;
   double chUpperStart, chUpperEnd, chLowerStart, chLowerEnd;
   DetectBreakoutPatterns(pattern, channelType, channelPct, chTStart, chTEnd,
                           chUpperStart, chUpperEnd, chLowerStart, chLowerEnd);
   DrawPatternOnChart(pattern);
   DrawChannelOnChart(channelType, chTStart, chTEnd, chUpperStart, chUpperEnd, chLowerStart, chLowerEnd);

   double atrForCandle[];
   ArraySetAsSeries(atrForCandle, true);
   double atrNowForCandle = (CopyBuffer(hATR, 0, 0, 1, atrForCandle) > 0) ? atrForCandle[0] : 0;

   CandleResult candle;
   DetectCandlePattern(atrNowForCandle, candle);
   InterpretCandleContext(candle, phaseBias, phaseLabel, pdZone, nearestZoneLabel, nearestZoneDist,
                           atrNowForCandle, sweepDetected, sweepDir, sessionQuality);
   DrawCandleOnChart(candle);

   // extra raw detail for the dashboard
   double rsiBufDisp[];
   ArraySetAsSeries(rsiBufDisp, true);
   double rsiNowDisp = (CopyBuffer(hRSI, 0, 0, 1, rsiBufDisp) > 0) ? rsiBufDisp[0] : 50.0;

   long tvDisp[];
   ArraySetAsSeries(tvDisp, true);
   int volRatioPct = 100;
   if(CopyTickVolume(_Symbol, _Period, 0, VolMAPeriod + 1, tvDisp) > 0)
     {
      double sumV = 0;
      for(int i = 1; i <= VolMAPeriod; i++) sumV += (double)tvDisp[i];
      double avgV = sumV / VolMAPeriod;
      if(avgV > 0) volRatioPct = (int)MathRound(((double)tvDisp[0] / avgV) * 100.0);
     }

   string biasOverall; int compositeScore; string compositeBreakdown;
   CalcComposite(phaseBias, phaseConfidence, sweepDetected, sweepDir, sweepConfidence,
                 pdZone, pdProbability, nearestZoneScore, sessionQuality, pattern,
                 biasOverall, compositeScore, compositeBreakdown);

   // computed once here (unconditionally, regardless of EnableTrading) so the diagnostic
   // log and the trade gates below both see the same values for this bar
   double spreadPoints    = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   int    openPositionsNow = CountOpenPositions();
   bool   wouldHaveTraded = sessionTradeOK && (spreadPoints <= MaxSpreadPoints) &&
                            (openPositionsNow < MaxConcurrentPositions) &&
                            (compositeScore >= MinCompositeScoreToTrade) &&
                            (biasOverall != "NEUTRAL");

   if(EnableDiagnosticLog)
      LogDiagnosticRow(phaseLabel, phaseBias, phaseConfidence, sweepDetected, sweepDir, sweepConfidence,
                        pdZone, pdProbability, nearestZoneScore, sessionName, sessionQuality, sessionTradeOK,
                        spreadPoints, pattern, compositeScore, compositeBreakdown, biasOverall,
                        openPositionsNow, wouldHaveTraded);

   DrawPanel(phaseLabel, phaseBias, phaseConfidence,
             sweepDetected, sweepDir, sweepConfidence,
             pdZone, pdStrength, pdProbability, pdSwingHigh, pdSwingLow, pdEq,
             nearestZoneLabel, nearestZoneScore, nearestZonePrice,
             sessionName, sessionVol, sessionQuality, sessionTradeOK,
             pattern, candle, channelType, channelPct,
             chUpperEnd, chLowerEnd,
             atrNowForCandle, rsiNowDisp, volRatioPct,
             biasOverall, compositeScore, compositeBreakdown);

   // --- Trade Execution (v5) ---
   ManageOpenPositions(atrNowForCandle, biasOverall);

   if(!EnableTrading)
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: EnableTrading=false (dashboard-only mode)"); return; }

   if(!sessionTradeOK)
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: session not open for trading (", sessionName, ")"); return; }

   if(spreadPoints > MaxSpreadPoints)
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: spread ", spreadPoints, " > max ", MaxSpreadPoints); return; }

   if(openPositionsNow >= MaxConcurrentPositions)
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: ", openPositionsNow, " open position(s) >= max ", MaxConcurrentPositions); return; }

   if(compositeScore < MinCompositeScoreToTrade)
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: score ", compositeScore, " < threshold ", MinCompositeScoreToTrade, " (bias was ", biasOverall, ")"); return; }

   if(biasOverall == "NEUTRAL")
     { if(VerboseTradeLog) Print("DEZZY_MI_v5 SKIP: composite bias is NEUTRAL (score ", compositeScore, ")"); return; }

   if(VerboseTradeLog) Print("DEZZY_MI_v5 ENTRY: all gates passed - ", biasOverall, " score=", compositeScore, " spread=", spreadPoints);
   ExecuteTrade(biasOverall == "BUY WATCH", atrNowForCandle);
  }

//+------------------------------------------------------------------+
//| TRADE EXECUTION ENGINE (v5)                                       |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Count open positions on this symbol carrying our magic number     |
//+------------------------------------------------------------------+
int CountOpenPositions()
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;
      count++;
     }
   return(count);
  }

//+------------------------------------------------------------------+
//| Find the nearest opposing S/R zone ahead of an entry -- resistance|
//| ahead of a buy, support ahead of a sell -- for zone-based TP.     |
//+------------------------------------------------------------------+
void FindNearestOpposingZone(bool isBuy, double entryPrice, double &zonePrice, bool &found)
  {
   found = false; zonePrice = 0;
   double bestDist = DBL_MAX;
   for(int z = 0; z < zoneCount; z++)
     {
      if(zones[z].isResistance != isBuy) continue; // buy wants resistance ahead, sell wants support ahead
      bool ahead = isBuy ? (zones[z].price > entryPrice) : (zones[z].price < entryPrice);
      if(!ahead) continue;
      double d = MathAbs(zones[z].price - entryPrice);
      if(d < bestDist) { bestDist = d; zonePrice = zones[z].price; found = true; }
     }
  }

//+------------------------------------------------------------------+
//| Lot sizing -- four modes matching DEZZY's usual EA convention:   |
//| 0 Fixed | 1 Risk% of Balance | 2 Risk% of Equity |                |
//| 3 Volatility-Scaled (risk% calc but sizes off ATR*SL_ATRmult      |
//| regardless of the actual stop distance used, useful when the      |
//| real SL is zone-based and much wider/narrower than ATR alone).    |
//+------------------------------------------------------------------+
double CalcLotSize(double slDistancePrice, double atrNow)
  {
   double lots = FixedLotSize;

   if(LotSizingMode != 0)
     {
      double basis = (LotSizingMode == 2) ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
      double riskAmount = basis * (RiskPercentPerTrade / 100.0);

      double effectiveSLDistance = (LotSizingMode == 3) ? (SL_ATRmult * atrNow) : slDistancePrice;
      if(effectiveSLDistance <= 0) effectiveSLDistance = SL_ATRmult * atrNow;

      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double valuePerPricePerLot = (tickSize > 0) ? tickValue / tickSize : tickValue;
      double slValuePerLot = effectiveSLDistance * valuePerPricePerLot;

      if(slValuePerLot > 0) lots = riskAmount / slValuePerLot;
     }

   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(lotStep > 0) lots = MathFloor(lots / lotStep) * lotStep;
   lots = MathMax(minLot, MathMin(maxLot, lots));
   return(lots);
  }

//+------------------------------------------------------------------+
//| Stop loss = ATR multiple from entry. Take profit = nearest        |
//| opposing zone ahead of entry if UseZoneBasedTP finds one,          |
//| otherwise SL distance * TP_RRmultiple.                             |
//+------------------------------------------------------------------+
void CalcStopLevels(bool isBuy, double atrNow, double entryPrice, double &slPrice, double &tpPrice)
  {
   double slDistance = SL_ATRmult * atrNow;
   slPrice = isBuy ? entryPrice - slDistance : entryPrice + slDistance;

   double tpDistance = slDistance * TP_RRmultiple;
   double defaultTp = isBuy ? entryPrice + tpDistance : entryPrice - tpDistance;

   if(UseZoneBasedTP)
     {
      double zonePrice; bool found;
      FindNearestOpposingZone(isBuy, entryPrice, zonePrice, found);
      tpPrice = found ? zonePrice : defaultTp;
     }
   else
      tpPrice = defaultTp;
  }

//+------------------------------------------------------------------+
//| Open a market order sized and stopped per the inputs above.      |
//+------------------------------------------------------------------+
void ExecuteTrade(bool isBuy, double atrNow)
  {
   if(atrNow <= 0) return;

   double entryPrice = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double slPrice, tpPrice;
   CalcStopLevels(isBuy, atrNow, entryPrice, slPrice, tpPrice);

   double slDistancePrice = MathAbs(entryPrice - slPrice);
   double lots = CalcLotSize(slDistancePrice, atrNow);
   if(lots <= 0) { Print("DEZZY_MI_v5: computed lot size <= 0, skipping trade"); return; }

   bool ok = isBuy ? trade.Buy(lots, _Symbol, entryPrice, slPrice, tpPrice, "DEZZY_MI_v5")
                    : trade.Sell(lots, _Symbol, entryPrice, slPrice, tpPrice, "DEZZY_MI_v5");
   if(!ok)
      Print("DEZZY_MI_v5: order failed - ", trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
//| Manage open positions: trailing stop once in sufficient profit,  |
//| and an optional early exit if the composite bias reverses.       |
//+------------------------------------------------------------------+
void ManageOpenPositions(double atrNow, string biasOverall)
  {
   if(atrNow <= 0) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;

      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      double curPrice = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      // Hold while the composite bias keeps agreeing with this position's direction.
      // Close once conviction fades to NEUTRAL (rather than waiting for an outright
      // flip) -- a new position only opens again once the normal entry gates see a
      // freshly confirmed direction (MinCompositeScoreToTrade + non-NEUTRAL bias).
      if(ExitOnBiasNeutral && biasOverall == "NEUTRAL")
        {
         trade.PositionClose(ticket);
         continue;
        }

      // Straight reversal (bias jumps directly to the opposite side without passing
      // through NEUTRAL first) -- still worth closing immediately rather than waiting.
      if(ExitOnBiasFlip)
        {
         bool flipped = isBuy ? (biasOverall == "SELL WATCH") : (biasOverall == "BUY WATCH");
         if(flipped)
           {
            trade.PositionClose(ticket);
            continue;
           }
        }

      if(EnableTrailingStop)
        {
         double profitDist = isBuy ? (curPrice - openPrice) : (openPrice - curPrice);
         if(profitDist > TrailStart_ATRmult * atrNow)
           {
            double newSL = isBuy ? curPrice - TrailStep_ATRmult * atrNow : curPrice + TrailStep_ATRmult * atrNow;
            bool improves = isBuy ? (curSL == 0 || newSL > curSL) : (curSL == 0 || newSL < curSL);
            if(improves)
               trade.PositionModify(ticket, newSL, curTP);
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Build S/R zones from fractal pivots over ZoneLookbackBars        |
//+------------------------------------------------------------------+
void BuildZones()
  {
   int n = ZoneLookbackBars + FractalPeriod * 2;
   double h[], l[], c[];
   datetime t[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(t, true);

   if(CopyHigh(_Symbol, _Period, 0, n, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, n, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, n, c) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, n, t)  <= 0) return;

   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   if(CopyBuffer(hATR, 0, 0, 1, atrBuf) <= 0) return;
   double atrNow = atrBuf[0];
   double tolerance = atrNow * ZoneToleranceATRmult;
   if(tolerance <= 0) tolerance = _Point * 10;

   ArrayResize(zones, 0);
   zoneCount = 0;

   int scanStart = FractalPeriod;
   int scanEnd   = n - FractalPeriod - 1;

   for(int i = scanStart; i <= scanEnd; i++)
     {
      bool isFractalHigh = true;
      bool isFractalLow  = true;
      for(int k = 1; k <= FractalPeriod; k++)
        {
         if(h[i] < h[i-k] || h[i] < h[i+k]) isFractalHigh = false;
         if(l[i] > l[i-k] || l[i] > l[i+k]) isFractalLow  = false;
        }

      if(isFractalHigh)
         AddOrUpdateZone(h[i], t[i], true, tolerance);
      if(isFractalLow)
         AddOrUpdateZone(l[i], t[i], false, tolerance);

      if(zoneCount >= MaxZones) break;
     }

   // classify strength for every zone
   for(int z = 0; z < zoneCount; z++)
      ClassifyZoneStrength(zones[z], tolerance);
  }

//+------------------------------------------------------------------+
void AddOrUpdateZone(double price, datetime tm, bool isRes, double tolerance)
  {
   for(int z = 0; z < zoneCount; z++)
     {
      if(zones[z].isResistance == isRes && MathAbs(zones[z].price - price) <= tolerance)
        {
         zones[z].touches++;
         zones[z].lastTouch = tm;
         zones[z].price = (zones[z].price + price) / 2.0; // recenter slightly
         return;
        }
     }
   if(zoneCount >= MaxZones) return;

   ArrayResize(zones, zoneCount + 1);
   zones[zoneCount].price       = price;
   zones[zoneCount].touches     = 1;
   zones[zoneCount].firstTouch  = tm;
   zones[zoneCount].lastTouch   = tm;
   zones[zoneCount].isResistance= isRes;
   zones[zoneCount].higherTFConfluence = false;
   zones[zoneCount].score       = 0;
   zones[zoneCount].label       = "WEAK";
   zoneCount++;
  }

//+------------------------------------------------------------------+
void ClassifyZoneStrength(SRZone &z, double tolerance)
  {
   bool confluence = false;
   if(UseHigherTFConfluence)
      confluence = CheckHigherTFConfluence(z.price, tolerance);
   z.higherTFConfluence = confluence;

   int base = 0;
   if(z.touches == 1) base = 20;
   else if(z.touches == 2) base = 45;
   else if(z.touches <= 4) base = 70;
   else base = 85;

   if(confluence) base += 15;
   if(base > 100) base = 100;

   z.score = base;

   if(base >= 85) z.label = "SUPER STRONG";
   else if(base >= 65) z.label = "STRONG";
   else if(base >= 40) z.label = "MEDIUM";
   else z.label = "WEAK";
  }

//+------------------------------------------------------------------+
//| Plot top zones on the chart as lines + strength labels           |
//+------------------------------------------------------------------+
void DrawZonesOnChart()
  {
   ObjectsDeleteAll(0, "DEZZY_Zone_");
   if(!ShowZonesOnChart)
     {
      ChartRedraw();
      return;
     }
   if(zoneCount <= 0) return;

   int idx[];
   ArrayResize(idx, zoneCount);
   for(int i = 0; i < zoneCount; i++) idx[i] = i;

   // selection sort descending by score (zoneCount is small, capped by MaxZones)
   for(int i = 0; i < zoneCount - 1; i++)
      for(int j = i + 1; j < zoneCount; j++)
         if(zones[idx[j]].score > zones[idx[i]].score)
           {
            int tmp = idx[i]; idx[i] = idx[j]; idx[j] = tmp;
           }

   datetime rightTime = TimeCurrent() + PeriodSeconds(_Period) * 20; // extend line/label past current price

   int plotted = 0;
   for(int n = 0; n < zoneCount && plotted < MaxZonesToPlot; n++)
     {
      SRZone z = zones[idx[n]];
      if(z.score < MinLabelStrengthScore) continue;

      color lineColor;
      int   lineWidth;
      if(z.score >= 85)      { lineColor = z.isResistance ? clrRed        : clrLime;         lineWidth = 3; }
      else if(z.score >= 65) { lineColor = z.isResistance ? clrOrange     : clrSpringGreen;   lineWidth = 2; }
      else                   { lineColor = z.isResistance ? clrGoldenrod  : clrYellowGreen;   lineWidth = 1; }

      string lineName = StringFormat("DEZZY_Zone_%d_L", idx[n]);
      ObjectCreate(0, lineName, OBJ_TREND, 0, z.firstTouch, z.price, rightTime, z.price);
      ObjectSetInteger(0, lineName, OBJPROP_COLOR, lineColor);
      ObjectSetInteger(0, lineName, OBJPROP_WIDTH, lineWidth);
      ObjectSetInteger(0, lineName, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, lineName, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, lineName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, lineName, OBJPROP_BACK, true);

      string labelName = StringFormat("DEZZY_Zone_%d_T", idx[n]);
      string labelTxt = StringFormat("%s %s %s (%d)%s",
                                      z.label,
                                      z.isResistance ? "R" : "S",
                                      DoubleToString(z.price, _Digits),
                                      z.touches,
                                      z.higherTFConfluence ? " HTF" : "");
      ObjectCreate(0, labelName, OBJ_TEXT, 0, rightTime, z.price);
      ObjectSetString(0, labelName, OBJPROP_TEXT, labelTxt);
      ObjectSetInteger(0, labelName, OBJPROP_COLOR, lineColor);
      ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, labelName, OBJPROP_ANCHOR, ANCHOR_LEFT);
      ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false);

      plotted++;
     }

   ChartRedraw();
  }

//+------------------------------------------------------------------+
bool CheckHigherTFConfluence(double price, double tolerance)
  {
   double h[], l[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   if(CopyHigh(_Symbol, ConfluenceTF, 0, ConfluenceBars, h) <= 0) return(false);
   if(CopyLow(_Symbol, ConfluenceTF, 0, ConfluenceBars, l)  <= 0) return(false);

   for(int i = 0; i < ConfluenceBars; i++)
     {
      if(MathAbs(h[i] - price) <= tolerance) return(true);
      if(MathAbs(l[i] - price) <= tolerance) return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Market phase: ACCUMULATION / DISTRIBUTION / TRENDING / NEUTRAL   |
//+------------------------------------------------------------------+
void DetectMarketPhase(string &phaseLabel, string &bias, int &confidence)
  {
   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   if(CopyBuffer(hATR, 0, 0, RangeLookback + 1, atrBuf) <= 0)
     { phaseLabel = "UNKNOWN"; bias = "NEUTRAL"; confidence = 0; return; }

   double atrNow = atrBuf[0];
   double atrAvg = 0;
   for(int i = 1; i <= RangeLookback; i++) atrAvg += atrBuf[i];
   atrAvg /= RangeLookback;
   bool tightRange = (atrNow < TightRangeRatio * atrAvg);

   double c[], h[], l[];
   long   tv[];
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(tv, true);
   int need = MathMax(RangeLookback, PhaseLookback) + 1;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0 ||
      CopyHigh(_Symbol, _Period, 0, need, h)  <= 0 ||
      CopyLow(_Symbol, _Period, 0, need, l)   <= 0 ||
      CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0)
     { phaseLabel = "UNKNOWN"; bias = "NEUTRAL"; confidence = 0; return; }

   double displacement = c[0] - c[PhaseLookback - 1];
   bool extendedUp   = displacement >  TrendDisplacementATR * atrNow;
   bool extendedDown = displacement < -TrendDisplacementATR * atrNow;

   double recentLow = l[ArrayMinimum(l, 0, RangeLookback)];
   double recentHigh= h[ArrayMaximum(h, 0, RangeLookback)];
   double tolerance = atrNow * ZoneToleranceATRmult;

   int touchesAtLow = 0, touchesAtHigh = 0;
   for(int i = 0; i < RangeLookback; i++)
     {
      if(MathAbs(l[i] - recentLow)  <= tolerance) touchesAtLow++;
      if(MathAbs(h[i] - recentHigh) <= tolerance) touchesAtHigh++;
     }

   int half = RangeLookback / 2;
   long downVolFirst = 0, downVolSecond = 0, upVolFirst = 0, upVolSecond = 0;
   for(int i = 0; i < RangeLookback; i++)
     {
      bool downBar = c[i] < ((i + 1 < need) ? c[i + 1] : c[i]); // close < previous close
      bool firstHalf = (i >= half); // series index: larger i = older bar => "first half" chronologically
      if(downBar) { if(firstHalf) downVolFirst += tv[i]; else downVolSecond += tv[i]; }
      else        { if(firstHalf) upVolFirst   += tv[i]; else upVolSecond   += tv[i]; }
     }

   bool nearLow  = MathAbs(c[0] - recentLow)  <= tolerance * 2.0;
   bool nearHigh = MathAbs(c[0] - recentHigh) <= tolerance * 2.0;

   bool accumulation = tightRange && touchesAtLow >= 2 && nearLow && (downVolSecond < downVolFirst);
   bool distribution = tightRange && touchesAtHigh >= 2 && nearHigh && extendedUp;

   if(accumulation)
     {
      phaseLabel = "ACCUMULATION"; bias = "BUY WATCH";
      confidence = 50;
      if(tightRange) confidence += 15;
      if(touchesAtLow >= 2) confidence += 15;
      if(downVolSecond < downVolFirst) confidence += 10;
      if(nearLow) confidence += 10;
     }
   else if(distribution)
     {
      phaseLabel = "DISTRIBUTION"; bias = "SELL WATCH";
      confidence = 50;
      if(tightRange) confidence += 15;
      if(touchesAtHigh >= 2) confidence += 15;
      if(extendedUp) confidence += 10;
      if(nearHigh) confidence += 10;
     }
   else if(extendedUp)
     { phaseLabel = "TRENDING UP"; bias = "BUY WATCH"; confidence = 55; }
   else if(extendedDown)
     { phaseLabel = "TRENDING DOWN"; bias = "SELL WATCH"; confidence = 55; }
   else
     { phaseLabel = "NEUTRAL / RANGE"; bias = "NEUTRAL"; confidence = 35; }

   if(confidence > 95) confidence = 95;
  }

//+------------------------------------------------------------------+
//| Liquidity sweep: wick beyond prior swing by X*ATR, closes back   |
//+------------------------------------------------------------------+
void DetectLiquiditySweep(bool &detected, string &direction, int &confidence)
  {
   detected = false; direction = "NONE"; confidence = 0;

   int need = SweepSwingLookback + SweepConfirmBars + 2;
   double h[], l[], c[];
   long tv[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;

   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   if(CopyBuffer(hATR, 0, 0, 1, atrBuf) <= 0) return;
   double atrNow = atrBuf[0];

   // swing high/low excluding the most recent SweepConfirmBars bars
   double swingHigh = -DBL_MAX, swingLow = DBL_MAX;
   for(int i = SweepConfirmBars; i < SweepConfirmBars + SweepSwingLookback; i++)
     {
      if(h[i] > swingHigh) swingHigh = h[i];
      if(l[i] < swingLow)  swingLow  = l[i];
     }

   double wickThreshold = SweepWickATRmult * atrNow;

   // bearish sweep: recent bar wicked above swingHigh, closed back below it
   for(int i = 0; i < SweepConfirmBars; i++)
     {
      if(h[i] > swingHigh + wickThreshold && c[i] < swingHigh)
        {
         detected = true; direction = "BEARISH REVERSAL (swept highs)";
         double excess = h[i] - swingHigh;
         confidence = 60 + (int)MathMin(30.0, (excess / wickThreshold) * 15.0);
         return;
        }
      // bullish sweep: recent bar wicked below swingLow, closed back above it
      if(l[i] < swingLow - wickThreshold && c[i] > swingLow)
        {
         detected = true; direction = "BULLISH REVERSAL (swept lows)";
         double excess = swingLow - l[i];
         confidence = 60 + (int)MathMin(30.0, (excess / wickThreshold) * 15.0);
         return;
        }
     }
  }

//+------------------------------------------------------------------+
//| Premium / Discount engine                                        |
//+------------------------------------------------------------------+
void CalcPremiumDiscount(string &zoneName, string &strength, int &probability,
                          double &swingHighOut, double &swingLowOut, double &eqOut)
  {
   double h[], l[], c[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   swingHighOut = 0; swingLowOut = 0; eqOut = 0;
   if(CopyHigh(_Symbol, _Period, 0, PD_SwingLookback, h) <= 0 ||
      CopyLow(_Symbol, _Period, 0, PD_SwingLookback, l)  <= 0 ||
      CopyClose(_Symbol, _Period, 0, 1, c) <= 0)
     { zoneName = "UNKNOWN"; strength = ""; probability = 50; return; }

   double swingHigh = h[ArrayMaximum(h, 0, PD_SwingLookback)];
   double swingLow  = l[ArrayMinimum(l, 0, PD_SwingLookback)];
   double range = swingHigh - swingLow;
   if(range <= 0) { zoneName = "UNKNOWN"; strength = ""; probability = 50; return; }

   double eq = (swingHigh + swingLow) / 2.0;
   double price = c[0];
   swingHighOut = swingHigh; swingLowOut = swingLow; eqOut = eq;

   double pct;
   if(price < eq)
     {
      zoneName = "DISCOUNT";
      pct = (eq - price) / (eq - swingLow) * 100.0;
     }
   else
     {
      zoneName = "PREMIUM";
      pct = (price - eq) / (swingHigh - eq) * 100.0;
     }

   if(pct > 60) strength = "STRONG";
   else if(pct > 30) strength = "MODERATE";
   else strength = "WEAK";

   // heuristic, not a fitted probability -- see file header note
   probability = (int)MathMin(90.0, 50.0 + pct * 0.4);
  }

//+------------------------------------------------------------------+
//| Session engine (GMT-based)                                       |
//+------------------------------------------------------------------+
void GetSessionInfo(string &sessionName, string &volatility, int &quality, bool &tradeOK)
  {
   datetime serverTime = TimeCurrent();
   int serverHour = (int)((serverTime % 86400) / 3600);
   int gmtHour = serverHour - BrokerGMTOffsetHrs;
   if(gmtHour < 0) gmtHour += 24;
   if(gmtHour >= 24) gmtHour -= 24;

   bool inAsian  = (gmtHour >= AsianStartGMT  && gmtHour < AsianEndGMT);
   bool inLondon = (gmtHour >= LondonStartGMT && gmtHour < LondonEndGMT);
   bool inNY     = (gmtHour >= NYStartGMT     && gmtHour < NYEndGMT);

   // tradeOK is now gated by the Trade*Session inputs, not hardcoded per session --
   // this file's default has only New York and Asian enabled.
   if(inLondon && inNY)
     { sessionName = "LONDON / NY OVERLAP"; volatility = "VERY HIGH"; quality = 90; tradeOK = TradeOverlapSession; }
   else if(inLondon)
     { sessionName = "LONDON"; volatility = "HIGH"; quality = 80; tradeOK = TradeLondonSession; }
   else if(inNY)
     { sessionName = "NEW YORK"; volatility = "HIGH"; quality = 78; tradeOK = TradeNYSession; }
   else if(inAsian)
     { sessionName = "ASIAN"; volatility = "LOW (range-building)"; quality = 40; tradeOK = TradeAsianSession; }
   else
     { sessionName = "OFF-SESSION / TRANSITION"; volatility = "LOW"; quality = 25; tradeOK = false; }
  }

//+------------------------------------------------------------------+
//| Nearest zone to current price (for display + confidence input)   |
//+------------------------------------------------------------------+
void GetNearestZoneInfo(string &txt, int &score, string &label, double &zonePrice, double &distance)
  {
   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double bestDist = DBL_MAX;
   int bestIdx = -1;
   for(int z = 0; z < zoneCount; z++)
     {
      double d = MathAbs(zones[z].price - price);
      if(d < bestDist) { bestDist = d; bestIdx = z; }
     }
   if(bestIdx < 0) { txt = "no zones found"; score = 0; label = "NONE"; zonePrice = price; distance = DBL_MAX; return; }

   string kind = zones[bestIdx].isResistance ? "Resistance" : "Support";
   txt = StringFormat("%s @ %s (%d touches%s)",
                       kind,
                       DoubleToString(zones[bestIdx].price, _Digits),
                       zones[bestIdx].touches,
                       zones[bestIdx].higherTFConfluence ? ", HTF confluence" : "");
   score = zones[bestIdx].score;
   label = zones[bestIdx].label;
   zonePrice = zones[bestIdx].price;
   distance = bestDist;
  }

//+------------------------------------------------------------------+
//| Composite confidence engine                                      |
//| v2 active weights (all 8 factors now live):                      |
//| Premium/Discount 15 | Phase 15 | Sweep 15 | Breakout Pattern 10 | |
//| Zone 15 | Session 10 | Volume 10 | Momentum 10  -> max = 100      |
//+------------------------------------------------------------------+
void CalcComposite(string phaseBias, int phaseConf,
                    bool sweepDetected, string sweepDir, int sweepConf,
                    string pdZone, int pdProb,
                    int zoneScore, int sessionQuality, PatternResult &pattern,
                    string &biasOverall, int &compositeScore, string &breakdown)
  {
   // momentum via RSI slope
   double rsiBuf[];
   ArraySetAsSeries(rsiBuf, true);
   int rsiOk = CopyBuffer(hRSI, 0, 0, 3, rsiBuf);
   double rsiNow = (rsiOk > 0) ? rsiBuf[0] : 50.0;
   bool momentumBull = (rsiOk >= 3) ? (rsiBuf[0] > rsiBuf[2]) : (rsiNow > 50);
   bool momentumBear = (rsiOk >= 3) ? (rsiBuf[0] < rsiBuf[2]) : (rsiNow < 50);

   // volume trend proxy (tick volume rising vs its MA)
   long tv[];
   ArraySetAsSeries(tv, true);
   bool volumeRising = false;
   if(CopyTickVolume(_Symbol, _Period, 0, VolMAPeriod + 1, tv) > 0)
     {
      double sum = 0;
      for(int i = 1; i <= VolMAPeriod; i++) sum += (double)tv[i];
      double avgVol = sum / VolMAPeriod;
      volumeRising = ((double)tv[0] > avgVol);
     }

   // establish overall directional bias by simple vote
   int bullVotes = 0, bearVotes = 0;
   if(phaseBias == "BUY WATCH") bullVotes++;
   if(phaseBias == "SELL WATCH") bearVotes++;
   if(pdZone == "DISCOUNT") bullVotes++;
   if(pdZone == "PREMIUM") bearVotes++;
   if(sweepDetected && StringFind(sweepDir, "BULLISH") >= 0) bullVotes++;
   if(sweepDetected && StringFind(sweepDir, "BEARISH") >= 0) bearVotes++;
   if(pattern.confirmed && pattern.bias == "BUY WATCH") bullVotes++;
   if(pattern.confirmed && pattern.bias == "SELL WATCH") bearVotes++;

   if(bullVotes > bearVotes) biasOverall = "BUY WATCH";
   else if(bearVotes > bullVotes) biasOverall = "SELL WATCH";
   else biasOverall = "NEUTRAL";

   bool wantBull = (biasOverall == "BUY WATCH");
   bool wantBear = (biasOverall == "SELL WATCH");

   int score = 0;
   string b = "";

   // Premium/Discount (15)
   int pdPts = 0;
   if((wantBull && pdZone == "DISCOUNT") || (wantBear && pdZone == "PREMIUM")) pdPts = 15;
   else if(pdZone != "UNKNOWN") pdPts = 5;
   score += pdPts; b += StringFormat("PremDisc:%d ", pdPts);

   // Phase (15)
   int phasePts = 0;
   if((wantBull && phaseBias == "BUY WATCH") || (wantBear && phaseBias == "SELL WATCH")) phasePts = 15;
   else if(phaseBias != "NEUTRAL") phasePts = 5;
   score += phasePts; b += StringFormat("Phase:%d ", phasePts);

   // Sweep (15)
   int sweepPts = 0;
   if(sweepDetected && ((wantBull && StringFind(sweepDir, "BULLISH") >= 0) ||
                        (wantBear && StringFind(sweepDir, "BEARISH") >= 0))) sweepPts = 15;
   score += sweepPts; b += StringFormat("Sweep:%d ", sweepPts);

   // Zone strength (15) -- scaled from 0-100 zone score
   int zonePts = (int)MathRound((zoneScore / 100.0) * 15.0);
   score += zonePts; b += StringFormat("Zone:%d ", zonePts);

   // Session (10)
   int sessionPts = (int)MathRound((sessionQuality / 100.0) * 10.0);
   score += sessionPts; b += StringFormat("Session:%d ", sessionPts);

   // Volume (10)
   int volPts = 0;
   if((wantBull && volumeRising) || (wantBear && volumeRising)) volPts = 10; // rising volume supports either strong move
   score += volPts; b += StringFormat("Vol:%d ", volPts);

   // Momentum (10)
   int momPts = 0;
   if((wantBull && momentumBull) || (wantBear && momentumBear)) momPts = 10;
   score += momPts; b += StringFormat("Mom:%d ", momPts);

   // Breakout Pattern (10) -- v2
   int patternPts = 0;
   if(pattern.confirmed && ((wantBull && pattern.bias == "BUY WATCH") ||
                            (wantBear && pattern.bias == "SELL WATCH")))
      patternPts = (int)MathRound((pattern.confidence / 100.0) * 10.0);
   score += patternPts; b += StringFormat("Breakout:%d ", patternPts);

   compositeScore = score; // out of 100 active points
   breakdown = b;
  }

//+------------------------------------------------------------------+
//| Dashboard rendering                                               |
//+------------------------------------------------------------------+
color BiasColor(string bias)
  {
   if(bias == "BUY WATCH")  return clrLime;
   if(bias == "SELL WATCH") return clrTomato;
   return clrSilver;
  }

void PushRow(string &lines[], color &colors[], int &n, string text, color col)
  {
   ArrayResize(lines, n + 1);
   ArrayResize(colors, n + 1);
   lines[n] = text; colors[n] = col; n++;
  }

void CreatePanel()
  {
   if(ObjectFind(0, "DEZZY_MI_BG") < 0)
     {
      ObjectCreate(0, "DEZZY_MI_BG", OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_XDISTANCE, PanelX - 8);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_YDISTANCE, PanelY - 8);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_XSIZE, PanelWidth);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_YSIZE, 300);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_BGCOLOR, PanelBGColor);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_COLOR, PanelBorderColor);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_BACK, false);
      ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_SELECTABLE, false);
     }
   if(ObjectFind(0, "DEZZY_MI_Header") < 0)
     {
      ObjectCreate(0, "DEZZY_MI_Header", OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_XDISTANCE, PanelX);
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_YDISTANCE, PanelY);
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_COLOR, clrGold);
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_FONTSIZE, PanelFontSize + 2);
      ObjectSetString(0, "DEZZY_MI_Header", OBJPROP_FONT, "Consolas Bold");
      ObjectSetString(0, "DEZZY_MI_Header", OBJPROP_TEXT, "DEZZY MARKET INTELLIGENCE  v4");
      ObjectSetInteger(0, "DEZZY_MI_Header", OBJPROP_SELECTABLE, false);
     }
   if(ObjectFind(0, "DEZZY_Legend") < 0)
     {
      ObjectCreate(0, "DEZZY_Legend", OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_XDISTANCE, 15);
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_YDISTANCE, 15);
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_CORNER, CORNER_RIGHT_UPPER);
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_COLOR, clrSilver);
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_FONTSIZE, 8);
      ObjectSetString(0, "DEZZY_Legend", OBJPROP_FONT, "Consolas");
      ObjectSetString(0, "DEZZY_Legend", OBJPROP_TEXT,
         "ZONES: line (red=resistance, green=support)\n" +
         "PATTERNS: dashed (blue=bullish, magenta=bearish)\n" +
         "CHANNEL: dotted gray rails\n" +
         "CANDLES: arrow (green=bullish, red=bearish)");
      ObjectSetInteger(0, "DEZZY_Legend", OBJPROP_SELECTABLE, false);
     }
  }

void RenderPanelRows(string &lines[], color &colors[], int n, int compositeScore, string biasOverall)
  {
   int rowStart  = PanelY + 20;
   int lineHeight = 14;

   ObjectsDeleteAll(0, "DEZZY_MI_Row_");
   for(int i = 0; i < n; i++)
     {
      string name = StringFormat("DEZZY_MI_Row_%d", i);
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, PanelX);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, rowStart + i * lineHeight);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_COLOR, colors[i]);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, PanelFontSize);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetString(0, name, OBJPROP_TEXT, lines[i]);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
     }

   // confidence bar under the last row
   int barY = rowStart + n * lineHeight + 6;
   int barWidth = PanelWidth - 16;
   color barColor = BiasColor(biasOverall);

   if(ObjectFind(0, "DEZZY_MI_ScoreBG") < 0)
      ObjectCreate(0, "DEZZY_MI_ScoreBG", OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_XDISTANCE, PanelX);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_YDISTANCE, barY);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_XSIZE, barWidth);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_YSIZE, 10);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_BGCOLOR, clrDimGray);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_BACK, false);
   ObjectSetInteger(0, "DEZZY_MI_ScoreBG", OBJPROP_SELECTABLE, false);

   if(ObjectFind(0, "DEZZY_MI_ScoreFill") < 0)
      ObjectCreate(0, "DEZZY_MI_ScoreFill", OBJ_RECTANGLE_LABEL, 0, 0, 0);
   int fillWidth = (int)MathMax(1, MathRound(barWidth * compositeScore / 100.0));
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_XDISTANCE, PanelX);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_YDISTANCE, barY);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_XSIZE, fillWidth);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_YSIZE, 10);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_BGCOLOR, barColor);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_BACK, false);
   ObjectSetInteger(0, "DEZZY_MI_ScoreFill", OBJPROP_SELECTABLE, false);

   // resize the panel background to fit exactly what was drawn
   int totalHeight = 20 + n * lineHeight + 10 + 20;
   ObjectSetInteger(0, "DEZZY_MI_BG", OBJPROP_YSIZE, totalHeight);

   ChartRedraw();
  }

void DrawPanel(string phaseLabel, string phaseBias, int phaseConf,
               bool sweepDetected, string sweepDir, int sweepConf,
               string pdZone, string pdStrength, int pdProb, double pdSwingHigh, double pdSwingLow, double pdEq,
               string nearestZoneLabel, int nearestZoneScore, double nearestZonePrice,
               string sessionName, string sessionVol, int sessionQuality, bool tradeOK,
               PatternResult &pattern, CandleResult &candle, string channelType, int channelPct,
               double chUpperNow, double chLowerNow,
               double atrNow, double rsiNow, int volRatioPct,
               string biasOverall, int compositeScore, string breakdown)
  {
   string lines[]; color colors[]; int n = 0;

   // --- Market Phase
   PushRow(lines, colors, n, StringFormat("MARKET PHASE: %s", phaseLabel), BiasColor(phaseBias));
   PushRow(lines, colors, n, StringFormat("  Bias: %s   Conf: %d%%", phaseBias, phaseConf), BiasColor(phaseBias));

   // --- Liquidity Sweep
   string sweepDirBias = sweepDetected ? (StringFind(sweepDir, "BULLISH") >= 0 ? "BUY WATCH" : "SELL WATCH") : "NEUTRAL";
   string sweepTxt = sweepDetected ? StringFormat("YES - %s (%d%%)", sweepDir, sweepConf) : "no";
   PushRow(lines, colors, n, StringFormat("LIQUIDITY SWEEP: %s", sweepTxt), BiasColor(sweepDirBias));

   // --- Breakout Pattern
   if(pattern.confirmed)
     {
      PushRow(lines, colors, n, StringFormat("BREAKOUT PATTERN: %s (%d%%) - %s", pattern.name, pattern.confidence, pattern.bias), BiasColor(pattern.bias));
      PushRow(lines, colors, n, StringFormat("  Level: %s", DoubleToString(pattern.level, _Digits)), clrSilver);
     }
   else
      PushRow(lines, colors, n, "BREAKOUT PATTERN: none confirmed", clrSilver);

   // --- Candle Pattern
   if(candle.patternName != "NONE")
     {
      PushRow(lines, colors, n, StringFormat("CANDLE: %s (%d%%) - %s", candle.patternName, candle.confidence, candle.direction), BiasColor(candle.direction));
      PushRow(lines, colors, n, StringFormat("  %s", candle.context), clrGray);
     }
   else
      PushRow(lines, colors, n, "CANDLE: no notable pattern", clrSilver);

   // --- Channel
   if(channelType != "NONE")
     {
      PushRow(lines, colors, n, StringFormat("CHANNEL: %s (price at %d%% of range)", channelType, channelPct), clrSkyBlue);
      PushRow(lines, colors, n, StringFormat("  Upper: %s   Lower: %s",
              DoubleToString(chUpperNow, _Digits), DoubleToString(chLowerNow, _Digits)), clrGray);
     }
   else
      PushRow(lines, colors, n, "CHANNEL: no clean parallel structure", clrSilver);

   // --- Premium / Discount
   color pdColor = (pdZone == "DISCOUNT") ? clrLime : (pdZone == "PREMIUM") ? clrTomato : clrSilver;
   PushRow(lines, colors, n, StringFormat("PREMIUM/DISCOUNT: %s (%s)  Prob: %d%%", pdZone, pdStrength, pdProb), pdColor);
   PushRow(lines, colors, n, StringFormat("  Eq: %s  High: %s  Low: %s",
           DoubleToString(pdEq, _Digits), DoubleToString(pdSwingHigh, _Digits), DoubleToString(pdSwingLow, _Digits)), clrGray);

   // --- Nearest Zone
   color zoneColor = (nearestZoneScore >= 65) ? clrGold : clrSilver;
   PushRow(lines, colors, n, StringFormat("NEAREST ZONE: %s  Score: %d/100", nearestZoneLabel, nearestZoneScore), zoneColor);
   PushRow(lines, colors, n, StringFormat("  Price: %s", DoubleToString(nearestZonePrice, _Digits)), clrGray);

   // --- Session
   PushRow(lines, colors, n, StringFormat("SESSION: %s | Vol: %s", sessionName, sessionVol), clrKhaki);
   PushRow(lines, colors, n, StringFormat("  Quality: %d%%  [%s]", sessionQuality, tradeOK ? "TRADE OK" : "WAIT"), tradeOK ? clrLime : clrOrange);

   // --- Raw indicators
   PushRow(lines, colors, n, StringFormat("ATR: %s   RSI: %s", DoubleToString(atrNow, _Digits), DoubleToString(rsiNow, 1)), clrSilver);
   PushRow(lines, colors, n, StringFormat("VOLUME: %d%% of average", volRatioPct), clrSilver);

   // --- separator
   PushRow(lines, colors, n, "------------------------------------", clrGray);

   // --- Composite
   PushRow(lines, colors, n, StringFormat("COMPOSITE BIAS: %s", biasOverall), BiasColor(biasOverall));
   PushRow(lines, colors, n, StringFormat("CONFIDENCE: %d / 100", compositeScore), BiasColor(biasOverall));
   PushRow(lines, colors, n, StringFormat("  %s", breakdown), clrGray);

   RenderPanelRows(lines, colors, n, compositeScore, biasOverall);
  }
//+------------------------------------------------------------------+
//| BREAKOUT PATTERN ENGINE (v2)                                      |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Breakout validity gate: close must clear the level, AND at least |
//| one of (volume above average, ATR expanding) must hold -- this   |
//| is the "YES: volume/ATR/close outside | NO: wick only, low vol"  |
//| rule from the original plan.                                     |
//+------------------------------------------------------------------+
bool IsValidBreakout(double level, bool breakoutUp, double closePrice,
                      double atrNow, double atrAvg, double volNow, double avgVol, int &conf)
  {
   double margin = BreakoutMinCloseATR * atrNow;
   bool closedBeyond = breakoutUp ? (closePrice > level + margin) : (closePrice < level - margin);
   if(!closedBeyond) { conf = 0; return(false); }

   bool volumeOK      = (avgVol > 0) && (volNow > avgVol * BreakoutVolumeMult);
   bool atrExpanding  = (atrAvg > 0) && (atrNow > atrAvg * BreakoutATRExpansionMult);

   conf = 55;
   if(volumeOK)     conf += 20;
   if(atrExpanding)  conf += 20;
   if(conf > 95) conf = 95;

   return(volumeOK || atrExpanding);
  }

//+------------------------------------------------------------------+
//| Simple least-squares linear regression: y = slope*x + intercept  |
//+------------------------------------------------------------------+
void LinearRegression(double &x[], double &y[], int n, double &slope, double &intercept)
  {
   double sumX = 0, sumY = 0, sumXY = 0, sumX2 = 0;
   for(int i = 0; i < n; i++)
     {
      sumX += x[i]; sumY += y[i]; sumXY += x[i] * y[i]; sumX2 += x[i] * x[i];
     }
   double denom = n * sumX2 - sumX * sumX;
   if(denom == 0) { slope = 0; intercept = (n > 0) ? sumY / n : 0; return; }
   slope = (n * sumXY - sumX * sumY) / denom;
   intercept = (sumY - slope * sumX) / n;
  }

//+------------------------------------------------------------------+
//| Bull/Bear Flag: strong impulse leg, then a shallow tight pullback,|
//| confirmed by a breakout of the pullback extreme in impulse dir.  |
//+------------------------------------------------------------------+
void DetectFlag(bool bullishFlag, double atrNow, double atrAvg, double avgVol, PatternResult &res)
  {
   res.name = bullishFlag ? "BULL FLAG" : "BEAR FLAG";
   res.bias = bullishFlag ? "BUY WATCH" : "SELL WATCH";
   res.confidence = 0;
   res.confirmed  = false;

   int need = FlagPullbackLookback + FlagImpulseLookback + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   int impStart = FlagPullbackLookback + 1;
   int impEnd   = FlagPullbackLookback + FlagImpulseLookback;

   double impulseStartPrice = c[impEnd];
   double impulseEndPrice   = c[impStart];
   double impulseMove = impulseEndPrice - impulseStartPrice;

   bool impulseUp   = impulseMove >  FlagMinImpulseATR * atrNow;
   bool impulseDown = impulseMove < -FlagMinImpulseATR * atrNow;
   if(bullishFlag  && !impulseUp)   return;
   if(!bullishFlag && !impulseDown) return;

   double pullbackHigh = h[ArrayMaximum(h, 1, FlagPullbackLookback)];
   double pullbackLow  = l[ArrayMinimum(l, 1, FlagPullbackLookback)];
   double pullbackRange = pullbackHigh - pullbackLow;
   double retracement = pullbackRange / MathAbs(impulseMove);
   if(retracement > FlagMaxRetracement) return;

   int conf = 0;
   bool valid;
   if(bullishFlag)
      valid = IsValidBreakout(pullbackHigh, true, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
   else
      valid = IsValidBreakout(pullbackLow, false, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
   if(!valid) return;

   res.confirmed  = true;
   res.confidence = conf;
   res.level      = bullishFlag ? pullbackHigh : pullbackLow;
   res.refTimeA   = tm[impEnd];
   res.refPriceA  = impulseStartPrice;
   res.refTimeB   = tm[1];
   res.refPriceB  = res.level;
  }

//+------------------------------------------------------------------+
//| Triangle: fractal swing highs/lows regressed to detect converging|
//| (symmetrical), flat-top (ascending), or flat-bottom (descending) |
//| structures, confirmed by a breakout of the projected trendline.  |
//+------------------------------------------------------------------+
void DetectTriangle(double atrNow, double atrAvg, double avgVol, PatternResult &res)
  {
   res.name = "TRIANGLE"; res.bias = "NEUTRAL"; res.confidence = 0; res.confirmed = false;

   int fp = TriangleFractalPeriod;
   int need = TriangleLookback + fp * 2 + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   double swingHighX[], swingHighY[], swingLowX[], swingLowY[];
   ArrayResize(swingHighX, TriangleLookback);
   ArrayResize(swingHighY, TriangleLookback);
   ArrayResize(swingLowX,  TriangleLookback);
   ArrayResize(swingLowY,  TriangleLookback);
   int nHigh = 0, nLow = 0;

   // skip bar0 (breakout candidate); x=0 is the oldest bar in window, x grows toward present
   for(int i = fp + 1; i <= TriangleLookback; i++)
     {
      bool isHigh = true, isLow = true;
      for(int k = 1; k <= fp; k++)
        {
         if(h[i] < h[i-k] || h[i] < h[i+k]) isHigh = false;
         if(l[i] > l[i-k] || l[i] > l[i+k]) isLow  = false;
        }
      double x = (double)(TriangleLookback - i);
      if(isHigh && nHigh < TriangleLookback) { swingHighX[nHigh] = x; swingHighY[nHigh] = h[i]; nHigh++; }
      if(isLow  && nLow  < TriangleLookback) { swingLowX[nLow]   = x; swingLowY[nLow]   = l[i]; nLow++;  }
     }

   if(nHigh < TriangleMinSwingsPerSide || nLow < TriangleMinSwingsPerSide) return;

   double slopeHigh, interceptHigh, slopeLow, interceptLow;
   LinearRegression(swingHighX, swingHighY, nHigh, slopeHigh, interceptHigh);
   LinearRegression(swingLowX,  swingLowY,  nLow,  slopeLow,  interceptLow);

   double flatThreshold = TriangleFlatSlopeATR * atrNow;
   bool highsDown = slopeHigh < -flatThreshold;
   bool highsFlat = MathAbs(slopeHigh) <= flatThreshold;
   bool lowsUp    = slopeLow  >  flatThreshold;
   bool lowsFlat  = MathAbs(slopeLow) <= flatThreshold;

   string triType = "";
   if(highsDown && lowsUp)        triType = "SYMMETRICAL TRIANGLE";
   else if(highsFlat && lowsUp)   triType = "ASCENDING TRIANGLE";
   else if(highsDown && lowsFlat) triType = "DESCENDING TRIANGLE";
   else return; // no clean compression structure

   double xNow = (double)TriangleLookback;
   double upperLevel = slopeHigh * xNow + interceptHigh;
   double lowerLevel = slopeLow  * xNow + interceptLow;

   int conf = 0; bool valid = false; bool breakoutUp = false;

   if(triType == "ASCENDING TRIANGLE")
     {
      valid = IsValidBreakout(upperLevel, true, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
      breakoutUp = true;
     }
   else if(triType == "DESCENDING TRIANGLE")
     {
      valid = IsValidBreakout(lowerLevel, false, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
      breakoutUp = false;
     }
   else
     {
      int confUp = 0, confDown = 0;
      bool validUp   = IsValidBreakout(upperLevel, true,  c[0], atrNow, atrAvg, (double)tv[0], avgVol, confUp);
      bool validDown = IsValidBreakout(lowerLevel, false, c[0], atrNow, atrAvg, (double)tv[0], avgVol, confDown);
      if(validUp && confUp >= confDown) { valid = true; conf = confUp;   breakoutUp = true;  }
      else if(validDown)                { valid = true; conf = confDown; breakoutUp = false; }
     }

   if(!valid) return;

   res.name       = triType;
   res.bias       = breakoutUp ? "BUY WATCH" : "SELL WATCH";
   res.confidence = conf;
   res.confirmed  = true;
   res.level      = breakoutUp ? upperLevel : lowerLevel;
   res.refTimeA   = tm[TriangleLookback];
   res.refPriceA  = breakoutUp ? interceptHigh : interceptLow;
   res.refTimeB   = tm[0];
   res.refPriceB  = res.level;
  }

//+------------------------------------------------------------------+
//| Double Top / Double Bottom: two comparable fractal peaks/troughs |
//| separated by a minimum gap, with a genuine neckline between them,|
//| confirmed by a close breaking the neckline.                      |
//+------------------------------------------------------------------+
void DetectDoublePattern(bool top, double atrNow, double atrAvg, double avgVol, PatternResult &res)
  {
   res.name = top ? "DOUBLE TOP" : "DOUBLE BOTTOM";
   res.bias = top ? "SELL WATCH" : "BUY WATCH";
   res.confidence = 0;
   res.confirmed  = false;

   int fp = TriangleFractalPeriod;
   int need = DoublePatternLookback + fp * 2 + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   int idxPoints[]; double pricePoints[];
   ArrayResize(idxPoints, DoublePatternLookback);
   ArrayResize(pricePoints, DoublePatternLookback);
   int nPoints = 0;

   for(int i = fp + 1; i <= DoublePatternLookback; i++)
     {
      bool isPoint = true;
      for(int k = 1; k <= fp; k++)
        {
         if(top) { if(h[i] < h[i-k] || h[i] < h[i+k]) isPoint = false; }
         else    { if(l[i] > l[i-k] || l[i] > l[i+k]) isPoint = false; }
        }
      if(isPoint && nPoints < DoublePatternLookback)
        {
         idxPoints[nPoints]   = i;
         pricePoints[nPoints] = top ? h[i] : l[i];
         nPoints++;
        }
     }

   if(nPoints < 2) return;

   double tolerance = DoubleToleranceATRmult * atrNow;

   for(int a = 0; a < nPoints; a++)
     {
      for(int b = a + 1; b < nPoints; b++)
        {
         int sep = idxPoints[b] - idxPoints[a];
         if(sep < DoubleMinSeparationBars) continue;
         if(MathAbs(pricePoints[a] - pricePoints[b]) > tolerance) continue;

         double necklinePrice = top ? DBL_MAX : -DBL_MAX;
         for(int j = idxPoints[a] + 1; j < idxPoints[b]; j++)
           {
            if(top) { if(l[j] < necklinePrice) necklinePrice = l[j]; }
            else    { if(h[j] > necklinePrice) necklinePrice = h[j]; }
           }
         if(necklinePrice == DBL_MAX || necklinePrice == -DBL_MAX) continue;

         double sepFromPeaks = top ? (MathMin(pricePoints[a], pricePoints[b]) - necklinePrice)
                                    : (necklinePrice - MathMax(pricePoints[a], pricePoints[b]));
         if(sepFromPeaks < tolerance) continue;

         int conf = 0;
         bool valid = IsValidBreakout(necklinePrice, !top, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
         if(!valid) continue;

         res.confirmed  = true;
         res.confidence = conf;
         res.level      = necklinePrice;
         res.refTimeA   = tm[idxPoints[a]];
         res.refPriceA  = pricePoints[a];
         res.refTimeB   = tm[idxPoints[b]];
         res.refPriceB  = pricePoints[b];
         return; // first valid match is sufficient for v1 of the pattern engine
        }
     }
  }

//+------------------------------------------------------------------+
//| Head & Shoulders / Inverse Head & Shoulders                       |
//| Three fractal extremes where the middle one is more extreme than |
//| the two outer ones (roughly equal "shoulders"), confirmed by a    |
//| close breaking the neckline connecting the two points between.   |
//+------------------------------------------------------------------+
void DetectHeadAndShoulders(bool topPattern, double atrNow, double atrAvg, double avgVol, PatternResult &res)
  {
   res.name = topPattern ? "HEAD AND SHOULDERS" : "INVERSE HEAD AND SHOULDERS";
   res.bias = topPattern ? "SELL WATCH" : "BUY WATCH";
   res.confidence = 0; res.confirmed = false;

   int fp = TriangleFractalPeriod;
   int need = HSLookback + fp * 2 + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   int idxPoints[]; double pricePoints[];
   ArrayResize(idxPoints, HSLookback);
   ArrayResize(pricePoints, HSLookback);
   int nPoints = 0;

   for(int i = fp + 1; i <= HSLookback; i++)
     {
      bool isPoint = true;
      for(int k = 1; k <= fp; k++)
        {
         if(topPattern) { if(h[i] < h[i-k] || h[i] < h[i+k]) isPoint = false; }
         else           { if(l[i] > l[i-k] || l[i] > l[i+k]) isPoint = false; }
        }
      if(isPoint && nPoints < HSLookback)
        {
         idxPoints[nPoints]   = i;
         pricePoints[nPoints] = topPattern ? h[i] : l[i];
         nPoints++;
        }
     }
   if(nPoints < 3) return;

   double shoulderTolerance = HSShoulderToleranceATRmult * atrNow;

   // scan consecutive triples: idx[i]=right shoulder (most recent), idx[i+1]=head, idx[i+2]=left shoulder (oldest)
   for(int i = 0; i <= nPoints - 3; i++)
     {
      int    idxRS = idxPoints[i],   idxHead = idxPoints[i+1],   idxLS = idxPoints[i+2];
      double pRS   = pricePoints[i], pHead   = pricePoints[i+1], pLS   = pricePoints[i+2];

      bool headExtreme = topPattern ? (pHead > pRS && pHead > pLS) : (pHead < pRS && pHead < pLS);
      if(!headExtreme) continue;
      if(MathAbs(pRS - pLS) > shoulderTolerance) continue;

      double neck1 = topPattern ? DBL_MAX : -DBL_MAX; int neck1Idx = -1;
      for(int j = idxRS + 1; j < idxHead; j++)
        {
         if(topPattern) { if(l[j] < neck1) { neck1 = l[j]; neck1Idx = j; } }
         else           { if(h[j] > neck1) { neck1 = h[j]; neck1Idx = j; } }
        }
      double neck2 = topPattern ? DBL_MAX : -DBL_MAX; int neck2Idx = -1;
      for(int j = idxHead + 1; j < idxLS; j++)
        {
         if(topPattern) { if(l[j] < neck2) { neck2 = l[j]; neck2Idx = j; } }
         else           { if(h[j] > neck2) { neck2 = h[j]; neck2Idx = j; } }
        }
      if(neck1Idx < 0 || neck2Idx < 0) continue;
      if(neck1 == DBL_MAX || neck1 == -DBL_MAX || neck2 == DBL_MAX || neck2 == -DBL_MAX) continue;
      if(neck2Idx == neck1Idx) continue;

      double slopePerIdx = (neck2 - neck1) / (double)(neck2Idx - neck1Idx);
      double necklineNow = neck1 - slopePerIdx * neck1Idx; // project to bar index 0 (current)

      int conf = 0;
      bool valid = IsValidBreakout(necklineNow, !topPattern, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
      if(!valid) continue;

      res.confirmed  = true;
      res.confidence = conf;
      res.level      = necklineNow;
      res.refTimeA   = tm[neck1Idx];
      res.refPriceA  = neck1;
      res.refTimeB   = tm[neck2Idx];
      res.refPriceB  = neck2;
      return; // first valid match is sufficient for v1 of this detector
     }
  }

//+------------------------------------------------------------------+
//| Rising / Falling Wedge                                            |
//| Both boundaries slope the same direction while converging         |
//| (narrowing range). Textbook bias: rising wedge breaks down,       |
//| falling wedge breaks up -- confirmed via the same breakout gate.  |
//+------------------------------------------------------------------+
void DetectWedge(bool risingWedge, double atrNow, double atrAvg, double avgVol, PatternResult &res)
  {
   res.name = risingWedge ? "RISING WEDGE" : "FALLING WEDGE";
   res.bias = risingWedge ? "SELL WATCH" : "BUY WATCH";
   res.confidence = 0; res.confirmed = false;

   int fp = TriangleFractalPeriod;
   int need = WedgeLookback + fp * 2 + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   double swingHighX[], swingHighY[], swingLowX[], swingLowY[];
   ArrayResize(swingHighX, WedgeLookback);
   ArrayResize(swingHighY, WedgeLookback);
   ArrayResize(swingLowX,  WedgeLookback);
   ArrayResize(swingLowY,  WedgeLookback);
   int nHigh = 0, nLow = 0;

   for(int i = fp + 1; i <= WedgeLookback; i++)
     {
      bool isHigh = true, isLow = true;
      for(int k = 1; k <= fp; k++)
        {
         if(h[i] < h[i-k] || h[i] < h[i+k]) isHigh = false;
         if(l[i] > l[i-k] || l[i] > l[i+k]) isLow  = false;
        }
      double x = (double)(WedgeLookback - i);
      if(isHigh && nHigh < WedgeLookback) { swingHighX[nHigh] = x; swingHighY[nHigh] = h[i]; nHigh++; }
      if(isLow  && nLow  < WedgeLookback) { swingLowX[nLow]   = x; swingLowY[nLow]   = l[i]; nLow++;  }
     }
   if(nHigh < TriangleMinSwingsPerSide || nLow < TriangleMinSwingsPerSide) return;

   double slopeHigh, interceptHigh, slopeLow, interceptLow;
   LinearRegression(swingHighX, swingHighY, nHigh, slopeHigh, interceptHigh);
   LinearRegression(swingLowX,  swingLowY,  nLow,  slopeLow,  interceptLow);

   double flatThreshold = TriangleFlatSlopeATR * atrNow;
   bool bothUp   = slopeHigh >  flatThreshold && slopeLow >  flatThreshold;
   bool bothDown = slopeHigh < -flatThreshold && slopeLow < -flatThreshold;

   double rangeStart = interceptHigh - interceptLow;
   double rangeEnd    = (slopeHigh * WedgeLookback + interceptHigh) - (slopeLow * WedgeLookback + interceptLow);
   bool converging = (rangeStart > 0) && (rangeEnd < rangeStart * 0.75); // range shrunk by >=25%

   if(risingWedge  && !(bothUp   && converging)) return;
   if(!risingWedge && !(bothDown && converging)) return;

   double xNow = (double)WedgeLookback;
   double upperLevel = slopeHigh * xNow + interceptHigh;
   double lowerLevel = slopeLow  * xNow + interceptLow;

   int conf = 0; bool valid;
   if(risingWedge) // textbook: breaks DOWN through the lower trendline
      valid = IsValidBreakout(lowerLevel, false, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
   else            // textbook: breaks UP through the upper trendline
      valid = IsValidBreakout(upperLevel, true, c[0], atrNow, atrAvg, (double)tv[0], avgVol, conf);
   if(!valid) return;

   res.confirmed  = true;
   res.confidence = conf;
   res.level      = risingWedge ? lowerLevel : upperLevel;
   res.refTimeA   = tm[WedgeLookback];
   res.refPriceA  = risingWedge ? interceptLow : interceptHigh;
   res.refTimeB   = tm[0];
   res.refPriceB  = res.level;
  }

//+------------------------------------------------------------------+
//| Channel: parallel (roughly equal-slope) upper/lower trendlines.  |
//| Reports type + price position within the channel even with no    |
//| breakout, since that's useful context on its own; also checks    |
//| for a channel-boundary breakout as a confirmable candidate.       |
//+------------------------------------------------------------------+
void DetectChannel(double atrNow, double atrAvg, double avgVol, PatternResult &res,
                    string &channelType, int &pricePositionPct,
                    datetime &tStart, datetime &tEnd,
                    double &upperStart, double &upperEnd, double &lowerStart, double &lowerEnd)
  {
   res.name = "CHANNEL"; res.bias = "NEUTRAL"; res.confidence = 0; res.confirmed = false;
   channelType = "NONE"; pricePositionPct = 50;
   tStart = 0; tEnd = 0; upperStart = 0; upperEnd = 0; lowerStart = 0; lowerEnd = 0;

   int fp = TriangleFractalPeriod;
   int need = ChannelLookback + fp * 2 + 2;
   double h[], l[], c[];
   long   tv[];
   datetime tm[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tv, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l)  <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTickVolume(_Symbol, _Period, 0, need, tv) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   double swingHighX[], swingHighY[], swingLowX[], swingLowY[];
   ArrayResize(swingHighX, ChannelLookback);
   ArrayResize(swingHighY, ChannelLookback);
   ArrayResize(swingLowX,  ChannelLookback);
   ArrayResize(swingLowY,  ChannelLookback);
   int nHigh = 0, nLow = 0;

   for(int i = fp + 1; i <= ChannelLookback; i++)
     {
      bool isHigh = true, isLow = true;
      for(int k = 1; k <= fp; k++)
        {
         if(h[i] < h[i-k] || h[i] < h[i+k]) isHigh = false;
         if(l[i] > l[i-k] || l[i] > l[i+k]) isLow  = false;
        }
      double x = (double)(ChannelLookback - i);
      if(isHigh && nHigh < ChannelLookback) { swingHighX[nHigh] = x; swingHighY[nHigh] = h[i]; nHigh++; }
      if(isLow  && nLow  < ChannelLookback) { swingLowX[nLow]   = x; swingLowY[nLow]   = l[i]; nLow++;  }
     }
   if(nHigh < TriangleMinSwingsPerSide || nLow < TriangleMinSwingsPerSide) return;

   double slopeHigh, interceptHigh, slopeLow, interceptLow;
   LinearRegression(swingHighX, swingHighY, nHigh, slopeHigh, interceptHigh);
   LinearRegression(swingLowX,  swingLowY,  nLow,  slopeLow,  interceptLow);

   double flatThreshold = TriangleFlatSlopeATR * atrNow;
   bool parallel = MathAbs(slopeHigh - slopeLow) <= flatThreshold;
   if(!parallel) return; // not a clean parallel structure

   if(slopeHigh > flatThreshold && slopeLow > flatThreshold)        channelType = "ASCENDING CHANNEL";
   else if(slopeHigh < -flatThreshold && slopeLow < -flatThreshold) channelType = "DESCENDING CHANNEL";
   else                                                             channelType = "HORIZONTAL CHANNEL";

   double xNow = (double)ChannelLookback;
   double upperLevel = slopeHigh * xNow + interceptHigh;
   double lowerLevel = slopeLow  * xNow + interceptLow;
   double width = upperLevel - lowerLevel;
   if(width <= 0) { channelType = "NONE"; return; }

   pricePositionPct = (int)MathRound(((c[0] - lowerLevel) / width) * 100.0);
   if(pricePositionPct < 0)   pricePositionPct = 0;
   if(pricePositionPct > 100) pricePositionPct = 100;

   tStart = tm[ChannelLookback]; tEnd = tm[0];
   upperStart = interceptHigh; upperEnd = upperLevel;
   lowerStart = interceptLow;  lowerEnd = lowerLevel;

   int confUp = 0, confDown = 0;
   bool validUp   = IsValidBreakout(upperLevel, true,  c[0], atrNow, atrAvg, (double)tv[0], avgVol, confUp);
   bool validDown = IsValidBreakout(lowerLevel, false, c[0], atrNow, atrAvg, (double)tv[0], avgVol, confDown);

   if(validUp && confUp >= confDown)
     {
      res.confirmed = true; res.confidence = confUp; res.bias = "BUY WATCH";
      res.name = channelType + " BREAKOUT"; res.level = upperLevel;
      res.refTimeA = tStart; res.refPriceA = interceptHigh;
      res.refTimeB = tEnd;   res.refPriceB = upperLevel;
     }
   else if(validDown)
     {
      res.confirmed = true; res.confidence = confDown; res.bias = "SELL WATCH";
      res.name = channelType + " BREAKOUT"; res.level = lowerLevel;
      res.refTimeA = tStart; res.refPriceA = interceptLow;
      res.refTimeB = tEnd;   res.refPriceB = lowerLevel;
     }
   // else: no breakout -- channelType/pricePositionPct still valid for display, res stays unconfirmed
  }

//+------------------------------------------------------------------+
//| Master pattern scan: runs all detectors, keeps the highest-       |
//| confidence CONFIRMED breakout. Also reports channel structure     |
//| (type + where price sits inside it) even when no breakout has     |
//| fired, since that context is useful on its own.                   |
//+------------------------------------------------------------------+
void DetectBreakoutPatterns(PatternResult &best,
                             string &channelType, int &channelPricePosPct,
                             datetime &chTStart, datetime &chTEnd,
                             double &chUpperStart, double &chUpperEnd,
                             double &chLowerStart, double &chLowerEnd)
  {
   best.name = "NONE"; best.bias = "NEUTRAL"; best.confidence = 0; best.confirmed = false;
   best.level = 0; best.refTimeA = 0; best.refPriceA = 0; best.refTimeB = 0; best.refPriceB = 0;
   channelType = "NONE"; channelPricePosPct = 50;
   chTStart = 0; chTEnd = 0; chUpperStart = 0; chUpperEnd = 0; chLowerStart = 0; chLowerEnd = 0;

   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   if(CopyBuffer(hATR, 0, 0, RangeLookback + 1, atrBuf) <= 0) return;
   double atrNow = atrBuf[0];
   double atrAvg = 0;
   for(int i = 1; i <= RangeLookback; i++) atrAvg += atrBuf[i];
   atrAvg /= RangeLookback;

   long tvA[];
   ArraySetAsSeries(tvA, true);
   double avgVol = 0;
   if(CopyTickVolume(_Symbol, _Period, 0, VolMAPeriod + 1, tvA) > 0)
     {
      double sum = 0;
      for(int i = 1; i <= VolMAPeriod; i++) sum += (double)tvA[i];
      avgVol = sum / VolMAPeriod;
     }

   PatternResult candidates[9];
   int nCandidates = 0;
   PatternResult r;

   DetectFlag(true, atrNow, atrAvg, avgVol, r);              if(r.confirmed) candidates[nCandidates++] = r;
   DetectFlag(false, atrNow, atrAvg, avgVol, r);             if(r.confirmed) candidates[nCandidates++] = r;
   DetectTriangle(atrNow, atrAvg, avgVol, r);                if(r.confirmed) candidates[nCandidates++] = r;
   DetectDoublePattern(true, atrNow, atrAvg, avgVol, r);     if(r.confirmed) candidates[nCandidates++] = r;
   DetectDoublePattern(false, atrNow, atrAvg, avgVol, r);    if(r.confirmed) candidates[nCandidates++] = r;
   DetectHeadAndShoulders(true, atrNow, atrAvg, avgVol, r);  if(r.confirmed) candidates[nCandidates++] = r;
   DetectHeadAndShoulders(false, atrNow, atrAvg, avgVol, r); if(r.confirmed) candidates[nCandidates++] = r;
   DetectWedge(true, atrNow, atrAvg, avgVol, r);             if(r.confirmed) candidates[nCandidates++] = r;
   DetectWedge(false, atrNow, atrAvg, avgVol, r);            if(r.confirmed) candidates[nCandidates++] = r;

   for(int i = 0; i < nCandidates; i++)
      if(candidates[i].confidence > best.confidence) best = candidates[i];

   PatternResult chanResult;
   DetectChannel(atrNow, atrAvg, avgVol, chanResult, channelType, channelPricePosPct,
                 chTStart, chTEnd, chUpperStart, chUpperEnd, chLowerStart, chLowerEnd);
   if(chanResult.confirmed && chanResult.confidence > best.confidence) best = chanResult;
  }

//+------------------------------------------------------------------+
//| Plot the confirmed pattern's key line + label on the chart       |
//+------------------------------------------------------------------+
void DrawPatternOnChart(PatternResult &pattern)
  {
   ObjectsDeleteAll(0, "DEZZY_Pattern_");
   if(!pattern.confirmed) { ChartRedraw(); return; }

   color col = (pattern.bias == "BUY WATCH") ? clrDeepSkyBlue : clrMagenta;

   string lineName = "DEZZY_Pattern_Line";
   ObjectCreate(0, lineName, OBJ_TREND, 0, pattern.refTimeA, pattern.refPriceA, pattern.refTimeB, pattern.refPriceB);
   ObjectSetInteger(0, lineName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, lineName, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, lineName, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, lineName, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, lineName, OBJPROP_SELECTABLE, false);

   string labelName = "DEZZY_Pattern_Label";
   ObjectCreate(0, labelName, OBJ_TEXT, 0, pattern.refTimeB, pattern.refPriceB);
   ObjectSetString(0, labelName, OBJPROP_TEXT, StringFormat("%s %d%% @ %s", pattern.name, pattern.confidence, DoubleToString(pattern.level, _Digits)));
   ObjectSetInteger(0, labelName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, labelName, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false);

   ChartRedraw();
  }
//+------------------------------------------------------------------+
//| CANDLESTICK PATTERN ENGINE (v3)                                   |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Shape-only detection. Hammer/Hanging Man and Shooting Star/       |
//| Inverted Hammer are geometrically identical -- they are labeled   |
//| "CONTEXT" here and resolved into an actual name + bias by         |
//| InterpretCandleContext() below, based on WHERE the shape appears. |
//+------------------------------------------------------------------+
void DetectCandlePattern(double atrNow, CandleResult &res)
  {
   res.patternName = "NONE"; res.direction = "NEUTRAL"; res.confidence = 0; res.context = "";

   int need = 4;
   double o[], h[], l[], c[];
   datetime tm[];
   ArraySetAsSeries(o, true);
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   ArraySetAsSeries(tm, true);
   if(CopyOpen(_Symbol, _Period, 0, need, o) <= 0) return;
   if(CopyHigh(_Symbol, _Period, 0, need, h) <= 0) return;
   if(CopyLow(_Symbol, _Period, 0, need, l) <= 0) return;
   if(CopyClose(_Symbol, _Period, 0, need, c) <= 0) return;
   if(CopyTime(_Symbol, _Period, 0, need, tm) <= 0) return;

   res.barTime = tm[0]; res.barHigh = h[0]; res.barLow = l[0]; res.barOpen = o[0]; res.barClose = c[0];

   double body0  = MathAbs(c[0] - o[0]);
   double range0 = h[0] - l[0];
   if(range0 <= 0) return;
   double upperWick0 = h[0] - MathMax(o[0], c[0]);
   double lowerWick0 = MathMin(o[0], c[0]) - l[0];
   bool   bullish0 = c[0] > o[0];
   bool   bearish0 = c[0] < o[0];

   double body1 = MathAbs(c[1] - o[1]);
   bool   bullish1 = c[1] > o[1];
   bool   bearish1 = c[1] < o[1];

   double body2 = MathAbs(c[2] - o[2]);
   bool   bullish2 = c[2] > o[2];
   bool   bearish2 = c[2] < o[2];
   double bar2Mid  = (o[2] + c[2]) / 2.0;

   // Morning Star (bullish reversal, 3-bar)
   if(bearish2 && body2 >= StarMinBodyATRmult * atrNow && body1 <= body2 * 0.3 &&
      bullish0 && c[0] > bar2Mid)
     { res.patternName = "MORNING STAR"; res.direction = "BUY WATCH"; res.confidence = 70; return; }

   // Evening Star (bearish reversal, 3-bar)
   if(bullish2 && body2 >= StarMinBodyATRmult * atrNow && body1 <= body2 * 0.3 &&
      bearish0 && c[0] < bar2Mid)
     { res.patternName = "EVENING STAR"; res.direction = "SELL WATCH"; res.confidence = 70; return; }

   // Engulfing
   if(bullish0 && bearish1 && o[0] <= c[1] && c[0] >= o[1])
     { res.patternName = "BULLISH ENGULFING"; res.direction = "BUY WATCH"; res.confidence = 65; return; }
   if(bearish0 && bullish1 && o[0] >= c[1] && c[0] <= o[1])
     { res.patternName = "BEARISH ENGULFING"; res.direction = "SELL WATCH"; res.confidence = 65; return; }

   // Marubozu (strong momentum candle, minimal wicks)
   if(body0 >= range0 * MarubozuBodyRatio)
     {
      res.patternName = bullish0 ? "BULLISH MARUBOZU" : "BEARISH MARUBOZU";
      res.direction   = bullish0 ? "BUY WATCH" : "SELL WATCH";
      res.confidence  = 60;
      return;
     }

   // Hammer / Hanging Man shape -- direction resolved by context
   if(body0 > 0 && lowerWick0 >= body0 * HammerWickMult && upperWick0 <= body0 * HammerOppWickRatio)
     { res.patternName = "HAMMER / HANGING MAN"; res.direction = "CONTEXT"; res.confidence = 55; return; }

   // Shooting Star / Inverted Hammer shape -- direction resolved by context
   if(body0 > 0 && upperWick0 >= body0 * HammerWickMult && lowerWick0 <= body0 * HammerOppWickRatio)
     { res.patternName = "SHOOTING STAR / INVERTED HAMMER"; res.direction = "CONTEXT"; res.confidence = 55; return; }

   // Harami (inside the prior candle's body, opposite color)
   if(bearish1 && bullish0 && o[0] >= MathMin(o[1], c[1]) && c[0] <= MathMax(o[1], c[1]) && body0 < body1)
     { res.patternName = "BULLISH HARAMI"; res.direction = "BUY WATCH"; res.confidence = 50; return; }
   if(bullish1 && bearish0 && o[0] <= MathMax(o[1], c[1]) && c[0] >= MathMin(o[1], c[1]) && body0 < body1)
     { res.patternName = "BEARISH HARAMI"; res.direction = "SELL WATCH"; res.confidence = 50; return; }

   // Inside Bar (compression / indecision)
   if(h[0] <= h[1] && l[0] >= l[1])
     { res.patternName = "INSIDE BAR"; res.direction = "NEUTRAL"; res.confidence = 40; return; }

   // Doji (indecision)
   if(body0 <= range0 * DojiBodyRatio)
     { res.patternName = "DOJI"; res.direction = "NEUTRAL"; res.confidence = 45; return; }
  }

//+------------------------------------------------------------------+
//| Context interpreter -- this is the part that actually answers    |
//| "what does this pattern mean here": same shape gets a different  |
//| name, bias, and confidence depending on where it shows up.       |
//+------------------------------------------------------------------+
void InterpretCandleContext(CandleResult &res, string phaseBias, string phaseLabel, string pdZone,
                             string nearestZoneLabel, double distToZone, double atrNow,
                             bool sweepDetected, string sweepDir, int sessionQuality)
  {
   if(res.patternName == "NONE") { res.context = "no notable candle pattern"; return; }

   bool nearZone = (atrNow > 0) && (distToZone <= CandleZoneProximityATRmult * atrNow);
   bool bullishSweepRecent = sweepDetected && StringFind(sweepDir, "BULLISH") >= 0;
   bool bearishSweepRecent = sweepDetected && StringFind(sweepDir, "BEARISH") >= 0;

   bool bullishContextStrong = (pdZone == "DISCOUNT") || (phaseLabel == "ACCUMULATION") || bullishSweepRecent;
   bool bearishContextStrong = (pdZone == "PREMIUM")  || (phaseLabel == "DISTRIBUTION") || bearishSweepRecent;

   // resolve the two context-dependent shapes into their real name + bias
   if(res.patternName == "HAMMER / HANGING MAN")
     {
      if(bullishContextStrong && !bearishContextStrong)
        { res.patternName = "HAMMER"; res.direction = "BUY WATCH"; }
      else if(bearishContextStrong && !bullishContextStrong)
        { res.patternName = "HANGING MAN"; res.direction = "SELL WATCH"; }
      else
        { res.direction = "NEUTRAL"; res.confidence = (int)MathMax(0, res.confidence - 15); }
     }
   if(res.patternName == "SHOOTING STAR / INVERTED HAMMER")
     {
      if(bearishContextStrong && !bullishContextStrong)
        { res.patternName = "SHOOTING STAR"; res.direction = "SELL WATCH"; }
      else if(bullishContextStrong && !bearishContextStrong)
        { res.patternName = "INVERTED HAMMER"; res.direction = "BUY WATCH"; }
      else
        { res.direction = "NEUTRAL"; res.confidence = (int)MathMax(0, res.confidence - 15); }
     }

   bool wantBull = (res.direction == "BUY WATCH");
   bool wantBear = (res.direction == "SELL WATCH");

   int conf = res.confidence;
   string ctx = "";

   if(nearZone) { conf += 15; ctx += StringFormat("at a %s zone; ", nearestZoneLabel); }
   else ctx += "away from any notable zone (lower reliability); ";

   if((wantBull && pdZone == "DISCOUNT") || (wantBear && pdZone == "PREMIUM"))
     { conf += 15; ctx += StringFormat("aligned with %s positioning; ", pdZone); }
   else if(pdZone == "DISCOUNT" || pdZone == "PREMIUM")
     { conf -= 10; ctx += StringFormat("fighting the %s positioning (lower reliability); ", pdZone); }

   if((wantBull && phaseBias == "BUY WATCH") || (wantBear && phaseBias == "SELL WATCH"))
     { conf += 10; ctx += StringFormat("agrees with market phase (%s); ", phaseLabel); }
   else if(phaseBias != "NEUTRAL" && phaseBias != res.direction && res.direction != "NEUTRAL")
     { conf -= 10; ctx += StringFormat("conflicts with market phase (%s); ", phaseLabel); }

   if((wantBull && bullishSweepRecent) || (wantBear && bearishSweepRecent))
     { conf += 15; ctx += "follows a matching liquidity sweep; "; }

   if(sessionQuality >= 70) { conf += 5; ctx += "active session (more reliable follow-through); "; }
   else ctx += "quiet session (weaker follow-through likely); ";

   if(conf > 95) conf = 95;
   if(conf < 10) conf = 10;
   res.confidence = conf;
   res.context = ctx;
  }

//+------------------------------------------------------------------+
//| Plot a marker + label at the candle where the pattern occurred   |
//+------------------------------------------------------------------+
void DrawCandleOnChart(CandleResult &candle)
  {
   ObjectsDeleteAll(0, "DEZZY_Candle_");
   if(candle.patternName == "NONE" || candle.direction == "NEUTRAL")
     { ChartRedraw(); return; }

   color col = (candle.direction == "BUY WATCH") ? clrLime : clrRed;
   bool  above = (candle.direction == "SELL WATCH"); // bearish label sits above the bar, bullish below

   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   double pad = (CopyBuffer(hATR, 0, 0, 1, atrBuf) > 0) ? atrBuf[0] * 0.3 : _Point * 50;
   double labelPrice = above ? candle.barHigh + pad : candle.barLow - pad;

   string arrowName = "DEZZY_Candle_Arrow";
   ObjectCreate(0, arrowName, OBJ_ARROW, 0, candle.barTime, labelPrice);
   ObjectSetInteger(0, arrowName, OBJPROP_ARROWCODE, above ? 234 : 233); // down arrow / up arrow (Wingdings)
   ObjectSetInteger(0, arrowName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, arrowName, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, arrowName, OBJPROP_SELECTABLE, false);

   string labelName = "DEZZY_Candle_Label";
   double textPrice = above ? labelPrice + pad * 0.6 : labelPrice - pad * 0.6;
   ObjectCreate(0, labelName, OBJ_TEXT, 0, candle.barTime, textPrice);
   ObjectSetString(0, labelName, OBJPROP_TEXT, StringFormat("%s %d%%", candle.patternName, candle.confidence));
   ObjectSetInteger(0, labelName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, labelName, OBJPROP_ANCHOR, above ? ANCHOR_BOTTOM : ANCHOR_TOP);
   ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false);

   ChartRedraw();
  }
//+------------------------------------------------------------------+
//| Plot the channel's two parallel rails + a type label, whenever a |
//| clean parallel structure exists (independent of a breakout).     |
//+------------------------------------------------------------------+
void DrawChannelOnChart(string channelType, datetime tStart, datetime tEnd,
                         double upperStart, double upperEnd, double lowerStart, double lowerEnd)
  {
   ObjectsDeleteAll(0, "DEZZY_Channel_");
   if(channelType == "NONE") { ChartRedraw(); return; }

   color col = clrDodgerBlue;

   string upperName = "DEZZY_Channel_Upper";
   ObjectCreate(0, upperName, OBJ_TREND, 0, tStart, upperStart, tEnd, upperEnd);
   ObjectSetInteger(0, upperName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, upperName, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, upperName, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, upperName, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, upperName, OBJPROP_SELECTABLE, false);

   string lowerName = "DEZZY_Channel_Lower";
   ObjectCreate(0, lowerName, OBJ_TREND, 0, tStart, lowerStart, tEnd, lowerEnd);
   ObjectSetInteger(0, lowerName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, lowerName, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, lowerName, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, lowerName, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, lowerName, OBJPROP_SELECTABLE, false);

   string labelName = "DEZZY_Channel_Label";
   ObjectCreate(0, labelName, OBJ_TEXT, 0, tEnd, upperEnd);
   ObjectSetString(0, labelName, OBJPROP_TEXT, channelType);
   ObjectSetInteger(0, labelName, OBJPROP_COLOR, col);
   ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, labelName, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false);

   ChartRedraw();
  }
//+------------------------------------------------------------------+
//| DIAGNOSTIC LOGGING (v5)                                           |
//| Appends one row per processed bar to DiagnosticLogFile, regardless|
//| of EnableTrading or any trade gate -- so a backtest can be        |
//| reviewed afterward to see the composite score's full trajectory,  |
//| which gate (if any) blocked each bar, and what MinCompositeScore- |
//| ToTrade / BrokerGMTOffsetHrs would actually need to be to fire.   |
//+------------------------------------------------------------------+
void LogDiagnosticRow(const string phaseLabel, const string phaseBias, const int phaseConfidence,
                       const bool sweepDetected, const string sweepDir, const int sweepConfidence,
                       const string pdZone, const int pdProbability, const int nearestZoneScore,
                       const string sessionName, const int sessionQuality, const bool sessionTradeOK,
                       const double spreadPoints, const PatternResult &pattern,
                       const int compositeScore, const string compositeBreakdown, const string biasOverall,
                       const int openPositionsNow, const bool wouldHaveTraded)
  {
   bool isNew = !FileIsExist(DiagnosticLogFile);
   int h = FileOpen(DiagnosticLogFile, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ';');
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);

   if(isNew)
      FileWrite(h, "time", "symbol", "tf",
                "phase_label", "phase_bias", "phase_conf",
                "sweep", "sweep_dir", "sweep_conf",
                "pd_zone", "pd_prob", "zone_score",
                "session", "session_quality", "session_trade_ok", "spread_points",
                "pattern_name", "pattern_confirmed", "pattern_conf",
                "composite_score", "bias_overall", "breakdown",
                "open_positions", "would_have_traded");

   FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), _Symbol, EnumToString(_Period),
             phaseLabel, phaseBias, phaseConfidence,
             sweepDetected ? "true" : "false", sweepDir, sweepConfidence,
             pdZone, pdProbability, nearestZoneScore,
             sessionName, sessionQuality, sessionTradeOK ? "true" : "false", spreadPoints,
             pattern.name, pattern.confirmed ? "true" : "false", pattern.confidence,
             compositeScore, biasOverall, compositeBreakdown,
             openPositionsNow, wouldHaveTraded ? "true" : "false");

   FileClose(h);
  }
//+------------------------------------------------------------------+
