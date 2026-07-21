//+------------------------------------------------------------------+
//| Journal.mqh                                                      |
//| "Learning Engine" from the master prompt, reduced to what MQL5   |
//| can actually do on its own: append every decision (and later     |
//| every closed trade's outcome) to CSV files in MQL5/Files so a    |
//| human -- or an external process -- can review which signals held |
//| up and which didn't. MQL5 cannot retrain itself; this is the     |
//| data trail that makes that review possible.                     |
//+------------------------------------------------------------------+
#ifndef LTMS_JOURNAL_MQH
#define LTMS_JOURNAL_MQH

#include "Types.mqh"

bool LTMS_JournalDecision(const string filename,const string symbol,const ENUM_TIMEFRAMES tf,
                           const ConfluenceSnapshot &c,const TradeDecision &d,
                           const string llmError,const ulong &tickets[])
  {
   bool isNew = !FileIsExist(filename);
   int h=FileOpen(filename,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI,';');
   if(h==INVALID_HANDLE)
      return false;
   FileSeek(h,0,SEEK_END);
   if(isNew)
      FileWrite(h,"time","symbol","tf","struct_score","liquidity_score","smc_score","mtf_score",
                "composite_score","hard_veto","veto_reason","direction","confidence","risk",
                "entry","sl","tp1","tp2","tp3","reason","llm_error","tickets");

   int digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
   string ticketsCsv="";
   for(int i=0;i<ArraySize(tickets);i++)
      ticketsCsv+=(i>0?"|":"")+(string)tickets[i];

   string dirTxt=(d.direction==DIR_BUY?"BUY":(d.direction==DIR_SELL?"SELL":"NO_TRADE"));

   FileWrite(h,TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),symbol,EnumToString(tf),
             DoubleToString(c.structure.score,1),DoubleToString(c.liquidity.score,1),
             DoubleToString(c.smc.score,1),DoubleToString(c.mtf.alignmentScore,1),
             DoubleToString(c.compositeScore,1),(c.hardVeto?"true":"false"),c.vetoReason,
             dirTxt,DoubleToString(d.confidence,1),d.riskRating,
             DoubleToString(d.entry,digits),DoubleToString(d.sl,digits),
             DoubleToString(d.tp1,digits),DoubleToString(d.tp2,digits),DoubleToString(d.tp3,digits),
             d.reason,llmError,ticketsCsv);
   FileClose(h);
   return true;
  }

bool LTMS_JournalOutcome(const string filename,const ulong ticket,const string symbol,
                          const double profit,const string note)
  {
   bool isNew = !FileIsExist(filename);
   int h=FileOpen(filename,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI,';');
   if(h==INVALID_HANDLE)
      return false;
   FileSeek(h,0,SEEK_END);
   if(isNew)
      FileWrite(h,"time","ticket","symbol","profit","note");
   FileWrite(h,TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),(string)ticket,symbol,
             DoubleToString(profit,2),note);
   FileClose(h);
   return true;
  }

#endif // LTMS_JOURNAL_MQH
