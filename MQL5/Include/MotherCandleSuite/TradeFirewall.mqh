//+------------------------------------------------------------------+
//| TradeFirewall.mqh                                                 |
//| Trade Permission Firewall: a chain of independent, named gates.   |
//| Each gate inspects one piece of context (consolidation state,     |
//| breakout freshness, volatility budget, liquidity draw quality,    |
//| range-vs-spread) and returns PERMIT/DENY with a plain-English      |
//| reason. Overall verdict is PERMIT only if every gate permits.     |
//|                                                                    |
//| This never places or suggests a specific trade -- it only answers |
//| "is the current context one where a trade should even be          |
//| considered, and why/why not." That answer, plus the itemised      |
//| gate log, is the decision-support output.                        |
//+------------------------------------------------------------------+
#ifndef MCS_TRADE_FIREWALL_MQH
#define MCS_TRADE_FIREWALL_MQH

#include "MCTypes.mqh"
#include "LiquidityMemoryMap.mqh"

bool MCS_EvaluateFirewall(const string symbol,const ENUM_TIMEFRAMES tf,
                           const MotherCandleSnapshot &mc,
                           const VolatilityBudgetSnapshot &vb,
                           const LiquidityMemoryLevel &map[],
                           const int freshnessBars,
                           const double minRangeSpreadMultiple,
                           const double currentPrice,
                           FirewallSnapshot &out)
  {
   out.gateCount=0;
   out.overall=FW_PERMIT;
   out.summary="";

   //--- Gate 1: a valid mother-candle range must exist at all
   FirewallGate g0;
   g0.name="Consolidation Present";
   if(mc.rangePoints<=0.0)
     {
      g0.verdict=FW_DENY;
      g0.reason="No valid mother-candle range detected yet.";
     }
   else
     {
      g0.verdict=FW_PERMIT;
      g0.reason=StringFormat("Mother range %.1f pts since %s",mc.rangePoints,TimeToString(mc.motherTime));
     }
   out.gates[out.gateCount++]=g0;

   //--- Gate 2: only consider a breakout while it is still fresh
   FirewallGate g1;
   g1.name="Breakout Freshness";
   if(mc.state!=MC_STATE_BROKEN_UP && mc.state!=MC_STATE_BROKEN_DOWN)
     {
      g1.verdict=FW_DENY;
      g1.reason="Still consolidating inside the mother candle; no breakout to evaluate.";
     }
   else
     {
      int barsSince=iBarShift(symbol,tf,mc.breakoutTime,false);
      if(barsSince<0 || barsSince>freshnessBars)
        {
         g1.verdict=FW_DENY;
         g1.reason=StringFormat("Breakout is stale (%d bars ago, limit %d).",MathMax(barsSince,0),freshnessBars);
        }
      else
        {
         g1.verdict=FW_PERMIT;
         g1.reason=StringFormat("Breakout %s occurred %d bar(s) ago.",
                                 mc.state==MC_STATE_BROKEN_UP?"up":"down",barsSince);
        }
     }
   out.gates[out.gateCount++]=g1;

   //--- Gate 3: the session must still have volatility budget left
   FirewallGate g2;
   g2.name="Volatility Budget";
   if(vb.budget<=0.0)
     {
      g2.verdict=FW_DENY;
      g2.reason="Volatility budget unavailable (insufficient ATR/day history).";
     }
   else if(vb.exhausted)
     {
      g2.verdict=FW_DENY;
      g2.reason=StringFormat("Session has used %.0f%% of its volatility budget; exhaustion risk.",vb.usedPct);
     }
   else
     {
      g2.verdict=FW_PERMIT;
      g2.reason=StringFormat("Session has used %.0f%% of its volatility budget.",vb.usedPct);
     }
   out.gates[out.gateCount++]=g2;

   //--- Gate 4: the breakout direction must still have untested liquidity ahead of it
   FirewallGate g3;
   g3.name="Liquidity Draw Quality";
   if(mc.state==MC_STATE_BROKEN_UP || mc.state==MC_STATE_BROKEN_DOWN)
     {
      bool aboveSide=(mc.state==MC_STATE_BROKEN_UP);
      LiquidityMemoryLevel target;
      if(MCS_MemoryMap_NearestUntested(map,currentPrice,aboveSide,target))
        {
         g3.verdict=FW_PERMIT;
         g3.reason=StringFormat("Untested %s-side liquidity resting at %s (formed %s).",
                                 aboveSide?"buy":"sell",
                                 DoubleToString(target.price,_Digits),
                                 TimeToString(target.formedTime));
        }
      else
        {
         g3.verdict=FW_DENY;
         g3.reason="No untested liquidity pool remains in the breakout direction; weak draw potential.";
        }
     }
   else
     {
      g3.verdict=FW_DENY;
      g3.reason="No active breakout, so there is no draw target to evaluate.";
     }
   out.gates[out.gateCount++]=g3;

   //--- Gate 5: the range must be meaningfully larger than the current spread
   FirewallGate g4;
   g4.name="Range vs Spread";
   double spreadPts=(double)SymbolInfoInteger(symbol,SYMBOL_SPREAD);
   double minRange=spreadPts*minRangeSpreadMultiple;
   if(mc.rangePoints<minRange)
     {
      g4.verdict=FW_DENY;
      g4.reason=StringFormat("Mother range %.1f pts is too tight vs spread %.1f pts (need >= %.1f).",
                              mc.rangePoints,spreadPts,minRange);
     }
   else
     {
      g4.verdict=FW_PERMIT;
      g4.reason=StringFormat("Mother range %.1f pts comfortably exceeds spread %.1f pts.",
                              mc.rangePoints,spreadPts);
     }
   out.gates[out.gateCount++]=g4;

   //--- aggregate
   out.overall=FW_PERMIT;
   string denyList="";
   for(int i=0;i<out.gateCount;i++)
      if(out.gates[i].verdict==FW_DENY)
        {
         out.overall=FW_DENY;
         denyList += (StringLen(denyList)>0? " | ":"") + out.gates[i].name+": "+out.gates[i].reason;
        }
   out.summary = (out.overall==FW_PERMIT)? "All gates clear -- context permits considering a trade." : denyList;
   return true;
  }

#endif // MCS_TRADE_FIREWALL_MQH
