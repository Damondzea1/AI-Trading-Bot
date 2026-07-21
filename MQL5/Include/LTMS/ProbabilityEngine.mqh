//+------------------------------------------------------------------+
//| ProbabilityEngine.mqh                                            |
//| Combines structure/liquidity/SMC/MTF scores into one composite   |
//| score and applies the "if evidence conflicts -> NO TRADE" rule   |
//| BEFORE any LLM call is made (cheap, deterministic, saves API     |
//| cost on obviously bad setups).                                   |
//|                                                                    |
//| EXTENSION POINTS (not implemented in this core slice -- add as   |
//| additional weighted terms in LTMS_BuildConfluence when ready):   |
//|   - newsScore      : MT5 built-in Economic Calendar (CalendarEvent|
//|                       / CalendarValue) around high-impact events |
//|   - sessionScore    : Asian/London/NY volatility & fake-breakout  |
//|                       statistics by time-of-day                  |
//|   - volumeScore     : tick volume climax/dry-up/divergence        |
//|   - momentumScore   : RSI/MACD/Stochastic/ADX via iRSI/iMACD/...  |
//|   - patternScore     : chart pattern + candlestick recognition    |
//|   - srScore          : support/resistance touch-count & reaction  |
//| Each would get a weight below and a slot in ConfluenceSnapshot   |
//| (Types.mqh) alongside structure/liquidity/smc/mtf.               |
//+------------------------------------------------------------------+
#ifndef LTMS_PROBABILITY_ENGINE_MQH
#define LTMS_PROBABILITY_ENGINE_MQH

#include "Types.mqh"
#include "Structure.mqh"
#include "Liquidity.mqh"
#include "SMC.mqh"
#include "MTFAlignment.mqh"

//--- weights must sum to 100
#define LTMS_W_STRUCTURE  30.0
#define LTMS_W_LIQUIDITY  20.0
#define LTMS_W_SMC        25.0
#define LTMS_W_MTF        25.0

//--- veto thresholds
#define LTMS_MIN_COMPOSITE        20.0   // |compositeScore| must exceed this to consider a trade at all
#define LTMS_DISAGREEMENT_FLOOR   20.0   // magnitude at which structure-vs-MTF disagreement counts as a veto

//+------------------------------------------------------------------+
//| Runs every quant module and folds the results into one snapshot. |
//+------------------------------------------------------------------+
bool LTMS_BuildConfluence(const string symbol,const ENUM_TIMEFRAMES executionTf,
                           const int structurePeriod,const int structureBars,
                           const double liquidityTolerancePoints,
                           const int obScanBars,const double impulseFactor,
                           const ENUM_TIMEFRAMES &mtfTimeframes[],const double &mtfWeights[],
                           ConfluenceSnapshot &out)
  {
   // NOTE: do not ZeroMemory() this struct -- ConfluenceSnapshot nests SMCSnapshot/MTFSnapshot,
   // both of which contain `string` members. The nested Analyze* calls below fully populate
   // structure/liquidity/smc/mtf themselves; only the top-level scalar/string fields need a reset here.
   out.compositeScore=0.0;
   out.suggestedDirection=DIR_NO_TRADE;
   out.hardVeto=false;
   out.vetoReason="";

   bool okStruct = LTMS_AnalyzeStructure(symbol,executionTf,structurePeriod,structureBars,out.structure);
   bool okLiq    = LTMS_AnalyzeLiquidity(symbol,executionTf,structurePeriod,structureBars,
                                          liquidityTolerancePoints,out.liquidity);
   bool okSmc    = LTMS_AnalyzeSMC(symbol,executionTf,structurePeriod,structureBars,
                                    obScanBars,impulseFactor,out.smc);
   bool okMtf    = LTMS_AnalyzeMTF(symbol,mtfTimeframes,mtfWeights,structurePeriod,structureBars,out.mtf);

   if(!okStruct || !okLiq || !okSmc || !okMtf)
     {
      out.hardVeto=true;
      out.vetoReason="Insufficient price history to compute one or more quant modules "+
                      "(struct="+(string)okStruct+" liq="+(string)okLiq+
                      " smc="+(string)okSmc+" mtf="+(string)okMtf+")";
      out.suggestedDirection=DIR_NO_TRADE;
      return true;
     }

   out.compositeScore = (out.structure.score*LTMS_W_STRUCTURE +
                          out.liquidity.score*LTMS_W_LIQUIDITY +
                          out.smc.score*LTMS_W_SMC +
                          out.mtf.alignmentScore*LTMS_W_MTF) / 100.0;
   out.compositeScore = MathMax(-100.0,MathMin(100.0,out.compositeScore));

   //--- veto 1: execution-timeframe structure openly disagrees with higher-timeframe bias
   bool structBull = out.structure.score>LTMS_DISAGREEMENT_FLOOR;
   bool structBear = out.structure.score<-LTMS_DISAGREEMENT_FLOOR;
   bool mtfBull    = out.mtf.alignmentScore>LTMS_DISAGREEMENT_FLOOR;
   bool mtfBear    = out.mtf.alignmentScore<-LTMS_DISAGREEMENT_FLOOR;

   if((structBull && mtfBear) || (structBear && mtfBull))
     {
      out.hardVeto=true;
      out.vetoReason=StringFormat(
         "Execution timeframe structure (score=%.1f) disagrees with higher-timeframe bias (score=%.1f)",
         out.structure.score,out.mtf.alignmentScore);
      out.suggestedDirection=DIR_NO_TRADE;
      return true;
     }

   //--- veto 2: composite conviction too weak / evidence too mixed
   if(MathAbs(out.compositeScore)<LTMS_MIN_COMPOSITE)
     {
      out.hardVeto=true;
      out.vetoReason=StringFormat("Composite score %.1f is below the minimum conviction threshold (%.1f)",
                                   out.compositeScore,LTMS_MIN_COMPOSITE);
      out.suggestedDirection=DIR_NO_TRADE;
      return true;
     }

   out.hardVeto=false;
   out.vetoReason="";
   out.suggestedDirection = (out.compositeScore>0.0)? DIR_BUY : DIR_SELL;
   return true;
  }

//+------------------------------------------------------------------+
//| BACKTEST-ONLY decision path: no LLM call. WebRequest does not     |
//| work inside Strategy Tester, so this derives a full decision      |
//| straight from the quant snapshot -- it does NOT get the LLM's     |
//| qualitative news/session/pattern judgment, only the deterministic |
//| structure/liquidity/SMC/MTF evidence that already cleared the     |
//| hard veto in LTMS_BuildConfluence.                                 |
//|                                                                    |
//| SL is placed beyond whichever is more protective of the last       |
//| structural swing point or the opposing resting-liquidity level,   |
//| plus an ATR buffer. TP1/2/3 are R-multiples of that stop distance.|
//+------------------------------------------------------------------+
bool LTMS_BuildQuantOnlyDecision(const string symbol,const ENUM_TIMEFRAMES tf,
                                  const ConfluenceSnapshot &c,
                                  const double slBufferAtrMult,
                                  const double tp1R,const double tp2R,const double tp3R,
                                  TradeDecision &decision)
  {
   decision.confidence=0.0;
   decision.riskRating="";
   decision.entry=0.0; decision.sl=0.0; decision.tp1=0.0; decision.tp2=0.0; decision.tp3=0.0;
   decision.reason="";
   decision.valid=false;
   decision.direction=DIR_NO_TRADE;

   if(c.suggestedDirection!=DIR_BUY && c.suggestedDirection!=DIR_SELL)
      return false;

   double atr=0.0;
   int atrHandle=iATR(symbol,tf,14);
   if(atrHandle!=INVALID_HANDLE)
     {
      double buf[];
      ArraySetAsSeries(buf,true);
      if(CopyBuffer(atrHandle,0,0,1,buf)>0) atr=buf[0];
      IndicatorRelease(atrHandle);
     }
   double buffer = atr*slBufferAtrMult;

   double ask=SymbolInfoDouble(symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(symbol,SYMBOL_BID);

   decision.direction=c.suggestedDirection;
   decision.confidence=MathAbs(c.compositeScore);
   decision.riskRating = (decision.confidence>=70.0? "Low" : (decision.confidence>=40.0? "Moderate" : "High"));

   double risk=0.0;
   if(c.suggestedDirection==DIR_BUY)
     {
      decision.entry = ask;
      double structuralStop = MathMin(c.structure.lastSwingLow,c.liquidity.sellSideLevel);
      decision.sl = structuralStop - buffer;
      risk = decision.entry-decision.sl;
      if(risk<=0.0) { decision.direction=DIR_NO_TRADE; return false; }
      decision.tp1 = decision.entry + risk*tp1R;
      decision.tp2 = decision.entry + risk*tp2R;
      decision.tp3 = decision.entry + risk*tp3R;
     }
   else
     {
      decision.entry = bid;
      double structuralStop = MathMax(c.structure.lastSwingHigh,c.liquidity.buySideLevel);
      decision.sl = structuralStop + buffer;
      risk = decision.sl-decision.entry;
      if(risk<=0.0) { decision.direction=DIR_NO_TRADE; return false; }
      decision.tp1 = decision.entry - risk*tp1R;
      decision.tp2 = decision.entry - risk*tp2R;
      decision.tp3 = decision.entry - risk*tp3R;
     }

   decision.reason=StringFormat(
      "Quant-only backtest mode (no LLM): composite=%.1f structure=%.1f liquidity=%.1f smc=%.1f mtf=%.1f",
      c.compositeScore,c.structure.score,c.liquidity.score,c.smc.score,c.mtf.alignmentScore);
   decision.valid=true;
   return true;
  }

#endif // LTMS_PROBABILITY_ENGINE_MQH
