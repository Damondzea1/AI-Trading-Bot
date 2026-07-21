//+------------------------------------------------------------------+
//| MTFAlignment.mqh                                                 |
//| Runs market-structure analysis across several timeframes and     |
//| aggregates them into a single alignment score. Higher timeframes |
//| should be given larger weights by the caller ("every lower       |
//| timeframe must align with the higher timeframe" from the master  |
//| prompt is enforced here as a weighted vote, not a hard filter --  |
//| the hard veto lives in the probability engine).                  |
//+------------------------------------------------------------------+
#ifndef LTMS_MTF_MQH
#define LTMS_MTF_MQH

#include "Types.mqh"
#include "Structure.mqh"

bool LTMS_AnalyzeMTF(const string symbol,
                      const ENUM_TIMEFRAMES &timeframes[],
                      const double &weights[],
                      const int period,const int bars,
                      MTFSnapshot &out)
  {
   // NOTE: do not ZeroMemory() this struct -- MTFSnapshot contains a `string` member (summary).
   out.htfBias=TREND_RANGING;
   out.alignmentScore=0.0;
   out.summary="";

   int n=ArraySize(timeframes);
   if(n==0 || ArraySize(weights)!=n)
      return false;

   double weightedSum=0.0,weightTotal=0.0;
   int bullVotes=0,bearVotes=0,rangeVotes=0;
   string summary="";

   for(int i=0;i<n;i++)
     {
      StructureSnapshot s;
      if(!LTMS_AnalyzeStructure(symbol,timeframes[i],period,bars,s))
         continue;

      weightedSum   += s.score*weights[i];
      weightTotal   += weights[i];

      string biasTxt = (s.bias==TREND_BULLISH? "BULL" : (s.bias==TREND_BEARISH? "BEAR" : "RANGE"));
      if(s.bias==TREND_BULLISH) bullVotes++;
      else if(s.bias==TREND_BEARISH) bearVotes++;
      else rangeVotes++;

      summary += EnumToString(timeframes[i])+":"+biasTxt+" ";
     }

   if(weightTotal<=0.0)
      return false;

   out.alignmentScore = MathMax(-100.0,MathMin(100.0,weightedSum/weightTotal));
   out.summary = summary;

   if(bullVotes>bearVotes && bullVotes>=rangeVotes)
      out.htfBias=TREND_BULLISH;
   else if(bearVotes>bullVotes && bearVotes>=rangeVotes)
      out.htfBias=TREND_BEARISH;
   else
      out.htfBias=TREND_RANGING;

   return true;
  }

#endif // LTMS_MTF_MQH
