//+------------------------------------------------------------------+
//|                                            LetTheMarketSpeak.mq5 |
//| "Let the Market Speak" -- hybrid quant/LLM EA.                   |
//|                                                                    |
//| Pipeline per new bar:                                             |
//|   1. Quant core computes Structure/Liquidity/SMC/MTF snapshots.   |
//|   2. ProbabilityEngine folds them into a composite score and      |
//|      applies a hard veto (contradictory evidence -> NO TRADE)     |
//|      BEFORE spending an LLM call.                                 |
//|   3. If not vetoed, the snapshot is sent to an LLM for final      |
//|      synthesis (news/session/pattern judgement the quant core     |
//|      doesn't compute) and a structured trade decision.            |
//|   4. The decision is validated against live price/stop-distance,  |
//|      sized by risk %, and executed as up to 3 TP legs.            |
//|   5. Every decision (and later every closed trade) is journaled   |
//|      to CSV as the "learning engine" data trail.                  |
//|                                                                    |
//| See MQL5/Include/LTMS/*.mqh for each module. See                  |
//| MQL5/Files/LTMS_MasterPrompt.txt for the system prompt sent to    |
//| the LLM -- edit that file to tune the qualitative reasoning       |
//| without recompiling.                                              |
//+------------------------------------------------------------------+
#property copyright "Let the Market Speak"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>
#include <LTMS\Types.mqh>
#include <LTMS\ProbabilityEngine.mqh>
#include <LTMS\LLMBridge.mqh>
#include <LTMS\TradeManager.mqh>
#include <LTMS\Journal.mqh>

//--- quant core inputs
input int    InpStructurePeriod        = 5;      // fractal bars on each side to confirm a swing
input int    InpStructureBars          = 300;     // lookback bars for structure/liquidity/SMC
input double InpLiquidityTolerancePts  = 15.0;    // points tolerance for "equal" highs/lows
input int    InpOBScanBars             = 30;      // bars scanned for order blocks
input double InpImpulseFactor          = 1.5;     // displacement candle must be >= avgBody * this

//--- multi-timeframe inputs (weight higher timeframes more heavily)
input ENUM_TIMEFRAMES InpMTF1          = PERIOD_H4;
input double          InpMTF1Weight    = 3.0;
input ENUM_TIMEFRAMES InpMTF2          = PERIOD_H1;
input double          InpMTF2Weight    = 2.0;
input ENUM_TIMEFRAMES InpMTF3          = PERIOD_M15;
input double          InpMTF3Weight    = 1.0;

//--- LLM bridge inputs
input string InpMasterPromptFile = "LTMS_MasterPrompt.txt"; // in <terminal data folder>\MQL5\Files\
input string InpLLMApiUrl        = "https://api.anthropic.com/v1/messages";
input string InpLLMApiKey        = "";                        // set your API key here, or load securely
input string InpLLMModel         = "claude-sonnet-5";
input int    InpLLMMaxTokens     = 500;
input double InpMinLLMConfidence = 65.0;                       // reject LLM decisions below this

//--- backtest inputs -- WebRequest (the LLM step) does not work inside Strategy Tester,
//--- so InpBacktestMode bypasses the LLM entirely and trades directly off the quant
//--- composite score. This only exercises Structure/Liquidity/SMC/MTF -- none of the
//--- LLM's news/session/pattern judgment -- so live/demo behavior will differ.
input bool   InpBacktestMode        = false;
input double InpBacktestSLBufferATR = 0.25;  // extra ATR buffer beyond the structural stop level
input double InpBacktestTP1R        = 1.0;   // TP1 as a multiple of the stop distance (R)
input double InpBacktestTP2R        = 2.0;
input double InpBacktestTP3R        = 3.0;

//--- execution/risk inputs
input double InpRiskPercent      = 0.5;      // % of equity risked per trade (across all TP legs combined)
input double InpMaxSpreadPoints  = 30.0;
input ulong  InpMagic            = 20260721;
input bool   InpOneTradeAtATime  = true;     // skip new signals while a position with this magic is open

//--- journal inputs
input string InpJournalFile = "LTMS_Journal.csv";
input string InpOutcomeFile = "LTMS_Outcomes.csv";

CTrade      g_trade;
datetime    g_lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   g_trade.SetExpertMagicNumber(InpMagic);
   g_lastBarTime = 0;

   if(StringLen(InpLLMApiKey)==0)
      Print("LTMS: InpLLMApiKey is empty -- the EA will compute quant scores but every signal ",
            "will fail at the LLM step until a key is set.");

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
  }

//+------------------------------------------------------------------+
bool IsNewBar()
  {
   datetime t = iTime(_Symbol,_Period,0);
   if(t==g_lastBarTime)
      return false;
   g_lastBarTime = t;
   return true;
  }

//+------------------------------------------------------------------+
int CountOpenPositions(const ulong magic)
  {
   int count=0;
   for(int i=0;i<PositionsTotal();i++)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==(long)magic)
         count++;
     }
   return count;
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   if(!IsNewBar())
      return;

   if(!SymbolInfoInteger(_Symbol,SYMBOL_TRADE_MODE) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
      return;

   double point  = SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   double ask    = SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid    = SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double spread = (point>0.0)? (ask-bid)/point : 0.0;
   if(spread>InpMaxSpreadPoints)
     {
      Print("LTMS: spread ",spread," pts exceeds InpMaxSpreadPoints, skipping this bar.");
      return;
     }

   if(InpOneTradeAtATime && CountOpenPositions(InpMagic)>0)
      return;

   //--- 1. quant core
   ENUM_TIMEFRAMES mtfTf[3];
   double mtfW[3];
   mtfTf[0]=InpMTF1; mtfW[0]=InpMTF1Weight;
   mtfTf[1]=InpMTF2; mtfW[1]=InpMTF2Weight;
   mtfTf[2]=InpMTF3; mtfW[2]=InpMTF3Weight;

   ConfluenceSnapshot confluence;
   if(!LTMS_BuildConfluence(_Symbol,_Period,InpStructurePeriod,InpStructureBars,
                             InpLiquidityTolerancePts,InpOBScanBars,InpImpulseFactor,
                             mtfTf,mtfW,confluence))
     {
      Print("LTMS: not enough price history to build a confluence snapshot yet.");
      return;
     }

   //--- 2. hard veto -- contradictory/weak evidence never reaches the LLM
   if(confluence.hardVeto)
     {
      // NOTE: TradeDecision holds `string` members -- initialize fields explicitly, do not ZeroMemory().
      TradeDecision noTrade;
      noTrade.confidence=0.0; noTrade.riskRating="";
      noTrade.entry=0.0; noTrade.sl=0.0; noTrade.tp1=0.0; noTrade.tp2=0.0; noTrade.tp3=0.0;
      noTrade.direction=DIR_NO_TRADE;
      noTrade.reason=confluence.vetoReason;
      noTrade.valid=true;
      ulong noTickets[];
      LTMS_JournalDecision(InpJournalFile,_Symbol,_Period,confluence,noTrade,"",noTickets);
      Print("LTMS: NO TRADE (quant veto) -- ",confluence.vetoReason);
      return;
     }

   //--- 3. decision: quant-only in backtest mode (no WebRequest in Strategy Tester), LLM synthesis otherwise
   TradeDecision decision;
   string llmError="";
   bool decisionOk;

   if(InpBacktestMode)
     {
      decisionOk = LTMS_BuildQuantOnlyDecision(_Symbol,_Period,confluence,
                                                InpBacktestSLBufferATR,
                                                InpBacktestTP1R,InpBacktestTP2R,InpBacktestTP3R,
                                                decision);
      if(!decisionOk)
         llmError="Quant-only decision could not derive a valid stop distance from the structure/liquidity levels";
     }
   else
     {
      decisionOk = LTMS_RequestLLMDecision(InpLLMApiUrl,InpLLMApiKey,InpLLMModel,InpLLMMaxTokens,
                                            InpMasterPromptFile,confluence,_Symbol,_Period,
                                            decision,llmError);
     }

   if(!decisionOk)
     {
      TradeDecision failedDecision;
      failedDecision.confidence=0.0; failedDecision.riskRating="";
      failedDecision.entry=0.0; failedDecision.sl=0.0;
      failedDecision.tp1=0.0; failedDecision.tp2=0.0; failedDecision.tp3=0.0;
      failedDecision.direction=DIR_NO_TRADE;
      failedDecision.reason=InpBacktestMode? "Quant-only decision failed" : "LLM call failed";
      ulong noTickets[];
      LTMS_JournalDecision(InpJournalFile,_Symbol,_Period,confluence,failedDecision,llmError,noTickets);
      Print("LTMS: decision step failed, treating as NO TRADE -- ",llmError);
      return;
     }

   //--- InpMinLLMConfidence gates the LLM's self-reported confidence; in backtest mode the quant
   //--- veto in LTMS_BuildConfluence already enforced the minimum composite-score conviction.
   if(decision.direction==DIR_NO_TRADE || (!InpBacktestMode && decision.confidence<InpMinLLMConfidence))
     {
      ulong noTickets[];
      LTMS_JournalDecision(InpJournalFile,_Symbol,_Period,confluence,decision,"",noTickets);
      Print("LTMS: NO TRADE (",(InpBacktestMode?"quant-only":"LLM"),") confidence=",decision.confidence," -- ",decision.reason);
      return;
     }

   //--- 4. size and execute
   ulong tickets[];
   bool filled = LTMS_ExecuteScaledTrade(g_trade,_Symbol,decision,InpRiskPercent,InpMagic,"LTMS",tickets);

   string execError = filled? "" : "Execution failed or was rejected by validation/broker";
   LTMS_JournalDecision(InpJournalFile,_Symbol,_Period,confluence,decision,execError,tickets);

   if(filled)
      Print("LTMS: ",(decision.direction==DIR_BUY?"BUY":"SELL")," confidence=",decision.confidence,
            " legs=",ArraySize(tickets)," reason=",decision.reason);
   else
      Print("LTMS: signal approved but execution failed -- ",execError);
  }

//+------------------------------------------------------------------+
//| Learning-engine hook: log every closed deal that belongs to this |
//| EA so outcomes can be compared against the original decision row |
//| in InpJournalFile (join on ticket).                               |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
  {
   if(trans.type!=TRADE_TRANSACTION_DEAL_ADD)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;
   if((ulong)HistoryDealGetInteger(trans.deal,DEAL_MAGIC)!=InpMagic)
      return;
   if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(trans.deal,DEAL_ENTRY)!=DEAL_ENTRY_OUT)
      return;

   string symbol = HistoryDealGetString(trans.deal,DEAL_SYMBOL);
   double profit = HistoryDealGetDouble(trans.deal,DEAL_PROFIT)+
                    HistoryDealGetDouble(trans.deal,DEAL_SWAP)+
                    HistoryDealGetDouble(trans.deal,DEAL_COMMISSION);
   ulong positionId = (ulong)HistoryDealGetInteger(trans.deal,DEAL_POSITION_ID);

   // positionId matches an entry in InpJournalFile's "tickets" column (see LTMS_ExecuteScaledTrade),
   // so the two CSVs can be joined to compare the original decision against what actually happened.
   LTMS_JournalOutcome(InpOutcomeFile,positionId,symbol,profit,"position_closed");
  }
//+------------------------------------------------------------------+
