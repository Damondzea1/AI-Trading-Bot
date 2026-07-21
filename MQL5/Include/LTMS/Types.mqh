//+------------------------------------------------------------------+
//| Types.mqh                                                        |
//| Shared enums/structs for the "Let the Market Speak" EA.          |
//| Every downstream module reads/writes these plain data snapshots  |
//| so the confluence engine and the LLM bridge stay decoupled from  |
//| how each score was computed.                                     |
//+------------------------------------------------------------------+
#ifndef LTMS_TYPES_MQH
#define LTMS_TYPES_MQH

enum ENUM_TREND_BIAS
  {
   TREND_BULLISH,
   TREND_BEARISH,
   TREND_RANGING
  };

enum ENUM_TRADE_DIRECTION
  {
   DIR_BUY,
   DIR_SELL,
   DIR_NO_TRADE
  };

//--- one detected swing high/low
struct SwingPoint
  {
   datetime time;
   double   price;
   bool     isHigh;
   int      shift;      // bar shift at detection time, 0 = current
  };

//--- market structure snapshot (HH/HL/LH/LL, BOS, CHOCH/MSS)
struct StructureSnapshot
  {
   ENUM_TREND_BIAS bias;
   bool            bosBullish;     // close broke above last confirmed swing high, in trend direction
   bool            bosBearish;     // close broke below last confirmed swing low, in trend direction
   bool            chochBullish;   // structure shift: bearish/ranging -> bullish
   bool            chochBearish;   // structure shift: bullish/ranging -> bearish
   double          lastSwingHigh;
   double          lastSwingLow;
   double          prevSwingHigh;
   double          prevSwingLow;
   int             confirmedSwings;
   double          score;          // -100..100, structural bullish/bearish bias strength
  };

//--- liquidity snapshot (equal highs/lows, pools, sweeps)
struct LiquiditySnapshot
  {
   bool   equalHighs;
   bool   equalLows;
   double buySideLevel;    // nearest resting liquidity pool above price
   double sellSideLevel;   // nearest resting liquidity pool below price
   bool   sweptBuySide;    // price wicked through buy-side pool and closed back below (bearish signal)
   bool   sweptSellSide;   // price wicked through sell-side pool and closed back above (bullish signal)
   double score;           // -100..100, positive = bullish implication
  };

//--- smart-money-concept snapshot (premium/discount, FVG, order blocks)
struct SMCSnapshot
  {
   string zone;             // "PREMIUM" | "DISCOUNT" | "EQUILIBRIUM"
   double equilibrium;
   double rangeHigh;
   double rangeLow;
   bool   bullishFVG;
   double fvgTopBull;
   double fvgBottomBull;
   bool   bearishFVG;
   double fvgTopBear;
   double fvgBottomBear;
   bool   bullishOB;
   double obHighBull;
   double obLowBull;
   bool   bearishOB;
   double obHighBear;
   double obLowBear;
   double score;            // -100..100
  };

//--- multi-timeframe alignment snapshot
struct MTFSnapshot
  {
   ENUM_TREND_BIAS htfBias;       // aggregated higher-timeframe bias
   double          alignmentScore; // -100..100, agreement across timeframes
   string          summary;
  };

//--- everything the probability engine combined, handed to the LLM as evidence
struct ConfluenceSnapshot
  {
   StructureSnapshot   structure;
   LiquiditySnapshot   liquidity;
   SMCSnapshot         smc;
   MTFSnapshot         mtf;
   double              compositeScore;       // -100..100
   ENUM_TRADE_DIRECTION suggestedDirection;  // pre-LLM quant lean
   bool                hardVeto;             // quant layer says the evidence is contradictory
   string              vetoReason;
  };

//--- final decision, either produced locally (veto) or returned by the LLM
struct TradeDecision
  {
   ENUM_TRADE_DIRECTION direction;
   double                confidence;   // 0..100
   string                riskRating;   // "Low" | "Moderate" | "High"
   double                entry;
   double                sl;
   double                tp1;
   double                tp2;
   double                tp3;
   string                reason;
   bool                  valid;        // false if parsing/API failed -> treat as NO TRADE
  };

#endif // LTMS_TYPES_MQH
