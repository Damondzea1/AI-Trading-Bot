//+------------------------------------------------------------------+
//| VolatilityBudget.mqh                                              |
//| Volatility Budget Gauge: estimates how much of the day's typical  |
//| range has already been spent. High usage late in a session flags  |
//| exhaustion risk (chasing a move that has little room left);       |
//| low usage flags a session that still has room to run.             |
//+------------------------------------------------------------------+
#ifndef MCS_VOLATILITY_BUDGET_MQH
#define MCS_VOLATILITY_BUDGET_MQH

#include "MCTypes.mqh"

//+------------------------------------------------------------------+
//| budgetMultiplier scales ATR into an expected full-day range.      |
//| exhaustionPct is the %-of-budget-used threshold the firewall      |
//| treats as "this move has already used up its room."               |
//| Day boundary is approximated by the broker-server D1 bar open --  |
//| a session-clock override can replace this later without changing  |
//| the struct/API.                                                   |
//+------------------------------------------------------------------+
bool MCS_AnalyzeVolatilityBudget(const string symbol,const ENUM_TIMEFRAMES tf,
                                  const int atrPeriod,const double budgetMultiplier,
                                  const double exhaustionPct,
                                  VolatilityBudgetSnapshot &out)
  {
   out.atr=0.0; out.sessionRange=0.0; out.budget=0.0; out.usedPct=0.0; out.exhausted=false;

   int atrHandle=iATR(symbol,tf,atrPeriod);
   if(atrHandle==INVALID_HANDLE)
      return false;

   double atrBuf[];
   ArraySetAsSeries(atrBuf,true);
   bool gotAtr = CopyBuffer(atrHandle,0,1,1,atrBuf)>=1; // last CLOSED bar's ATR
   IndicatorRelease(atrHandle);
   if(!gotAtr)
      return false;
   out.atr=atrBuf[0];

   datetime dayStart=iTime(symbol,PERIOD_D1,0);
   if(dayStart==0)
      return false;

   MqlRates dayRates[];
   ArraySetAsSeries(dayRates,false);
   int copied=CopyRates(symbol,tf,dayStart,TimeCurrent(),dayRates);
   if(copied<1)
      return false;

   double hi=dayRates[0].high,lo=dayRates[0].low;
   for(int i=1;i<copied;i++)
     {
      hi=MathMax(hi,dayRates[i].high);
      lo=MathMin(lo,dayRates[i].low);
     }
   out.sessionRange=hi-lo;
   out.budget=out.atr*budgetMultiplier;
   if(out.budget<=0.0)
      return false;

   out.usedPct=MathMax(0.0,MathMin(200.0,(out.sessionRange/out.budget)*100.0));
   out.exhausted=(out.usedPct>=exhaustionPct);
   return true;
  }

#endif // MCS_VOLATILITY_BUDGET_MQH
