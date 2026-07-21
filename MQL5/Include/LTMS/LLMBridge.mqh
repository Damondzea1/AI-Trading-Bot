//+------------------------------------------------------------------+
//| LLMBridge.mqh                                                    |
//| Sends the quant confluence snapshot to an LLM (Anthropic Messages|
//| API by default) for final synthesis, and parses the reply back   |
//| into a TradeDecision.                                            |
//|                                                                    |
//| IMPORTANT: WebRequest only works on a live/demo chart with the   |
//| target URL whitelisted under Tools -> Options -> Expert Advisors |
//| -> "Allow WebRequest for listed URL". It is NOT available inside |
//| the Strategy Tester for historical backtests -- for backtesting  |
//| the pure-quant modules (Structure/Liquidity/SMC/MTF) on their    |
//| own, or stub LTMS_RequestLLMDecision to return a canned decision.|
//+------------------------------------------------------------------+
#ifndef LTMS_LLMBRIDGE_MQH
#define LTMS_LLMBRIDGE_MQH

#include "Types.mqh"
#include "JsonUtil.mqh"

bool LTMS_LoadMasterPrompt(const string filename,string &result)
  {
   result="";
   int h=FileOpen(filename,FILE_READ|FILE_TXT|FILE_ANSI);
   if(h==INVALID_HANDLE)
      return false;
   while(!FileIsEnding(h))
      result+=FileReadString(h)+"\n";
   FileClose(h);
   return StringLen(result)>0;
  }

string LTMS_BuildSnapshotJson(const ConfluenceSnapshot &c,const string symbol,const ENUM_TIMEFRAMES tf)
  {
   double bid=SymbolInfoDouble(symbol,SYMBOL_BID);
   double ask=SymbolInfoDouble(symbol,SYMBOL_ASK);
   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   double spreadPts=(point>0.0)? (ask-bid)/point : 0.0;
   int digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);

   double atr=0.0;
   int atrHandle=iATR(symbol,tf,14);
   if(atrHandle!=INVALID_HANDLE)
     {
      double buf[];
      ArraySetAsSeries(buf,true);
      if(CopyBuffer(atrHandle,0,0,1,buf)>0) atr=buf[0];
      IndicatorRelease(atrHandle);
     }

   string dirTxt    = (c.suggestedDirection==DIR_BUY? "BUY" : (c.suggestedDirection==DIR_SELL? "SELL" : "NO_TRADE"));
   string structBias= (c.structure.bias==TREND_BULLISH? "BULLISH" : (c.structure.bias==TREND_BEARISH? "BEARISH" : "RANGING"));
   string mtfBias   = (c.mtf.htfBias==TREND_BULLISH? "BULLISH" : (c.mtf.htfBias==TREND_BEARISH? "BEARISH" : "RANGING"));

   string json="{";
   json+="\"symbol\":\""+symbol+"\",";
   json+="\"timeframe\":\""+EnumToString(tf)+"\",";
   json+="\"time\":\""+TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES)+"\",";
   json+="\"bid\":"+DoubleToString(bid,digits)+",";
   json+="\"ask\":"+DoubleToString(ask,digits)+",";
   json+="\"spread_points\":"+DoubleToString(spreadPts,1)+",";
   json+="\"atr\":"+DoubleToString(atr,digits)+",";
   json+="\"structure\":{";
   json+= "\"bias\":\""+structBias+"\",";
   json+= "\"bos_bullish\":"+(c.structure.bosBullish?"true":"false")+",";
   json+= "\"bos_bearish\":"+(c.structure.bosBearish?"true":"false")+",";
   json+= "\"choch_bullish\":"+(c.structure.chochBullish?"true":"false")+",";
   json+= "\"choch_bearish\":"+(c.structure.chochBearish?"true":"false")+",";
   json+= "\"last_swing_high\":"+DoubleToString(c.structure.lastSwingHigh,digits)+",";
   json+= "\"last_swing_low\":"+DoubleToString(c.structure.lastSwingLow,digits)+",";
   json+= "\"score\":"+DoubleToString(c.structure.score,1);
   json+="},";
   json+="\"liquidity\":{";
   json+= "\"equal_highs\":"+(c.liquidity.equalHighs?"true":"false")+",";
   json+= "\"equal_lows\":"+(c.liquidity.equalLows?"true":"false")+",";
   json+= "\"buy_side_level\":"+DoubleToString(c.liquidity.buySideLevel,digits)+",";
   json+= "\"sell_side_level\":"+DoubleToString(c.liquidity.sellSideLevel,digits)+",";
   json+= "\"swept_buy_side\":"+(c.liquidity.sweptBuySide?"true":"false")+",";
   json+= "\"swept_sell_side\":"+(c.liquidity.sweptSellSide?"true":"false")+",";
   json+= "\"score\":"+DoubleToString(c.liquidity.score,1);
   json+="},";
   json+="\"smc\":{";
   json+= "\"zone\":\""+c.smc.zone+"\",";
   json+= "\"equilibrium\":"+DoubleToString(c.smc.equilibrium,digits)+",";
   json+= "\"bullish_fvg\":"+(c.smc.bullishFVG?"true":"false")+",";
   json+= "\"bearish_fvg\":"+(c.smc.bearishFVG?"true":"false")+",";
   json+= "\"bullish_ob\":"+(c.smc.bullishOB?"true":"false")+",";
   json+= "\"bearish_ob\":"+(c.smc.bearishOB?"true":"false")+",";
   json+= "\"score\":"+DoubleToString(c.smc.score,1);
   json+="},";
   json+="\"mtf\":{";
   json+= "\"bias\":\""+mtfBias+"\",";
   json+= "\"alignment_score\":"+DoubleToString(c.mtf.alignmentScore,1)+",";
   json+= "\"summary\":\""+LTMS_JsonEscape(c.mtf.summary)+"\"";
   json+="},";
   json+="\"composite_score\":"+DoubleToString(c.compositeScore,1)+",";
   json+="\"quant_suggested_direction\":\""+dirTxt+"\"";
   json+="}";
   return json;
  }

//+------------------------------------------------------------------+
//| Calls the LLM and parses its reply into decision. Returns false  |
//| on transport/parse failure (caller must treat that as NO TRADE); |
//| errorOut carries a human-readable diagnostic for the journal/log.|
//+------------------------------------------------------------------+
bool LTMS_RequestLLMDecision(const string apiUrl,const string apiKey,const string model,
                              const int maxTokens,const string masterPromptFile,
                              const ConfluenceSnapshot &confluence,const string symbol,const ENUM_TIMEFRAMES tf,
                              TradeDecision &decision,string &errorOut)
  {
   // NOTE: do not ZeroMemory() this struct -- TradeDecision contains `string` members (riskRating, reason).
   decision.direction=DIR_NO_TRADE;
   decision.confidence=0.0;
   decision.riskRating="";
   decision.entry=0.0; decision.sl=0.0; decision.tp1=0.0; decision.tp2=0.0; decision.tp3=0.0;
   decision.reason="";
   decision.valid=false;
   errorOut="";

   string systemPrompt;
   if(!LTMS_LoadMasterPrompt(masterPromptFile,systemPrompt))
     {
      errorOut="Could not load master prompt file: "+masterPromptFile+
               " (place it in <terminal data folder>\\MQL5\\Files\\)";
      return false;
     }

   string snapshotJson=LTMS_BuildSnapshotJson(confluence,symbol,tf);

   string body="{";
   body+="\"model\":\""+model+"\",";
   body+="\"max_tokens\":"+(string)maxTokens+",";
   body+="\"system\":\""+LTMS_JsonEscape(systemPrompt)+"\",";
   body+="\"messages\":[{\"role\":\"user\",\"content\":\""+LTMS_JsonEscape(snapshotJson)+"\"}]";
   body+="}";

   uchar data[];
   int written=StringToCharArray(body,data,0,StringLen(body),CP_UTF8);
   if(written>0 && ArraySize(data)>0 && data[ArraySize(data)-1]==0)
      ArrayResize(data,ArraySize(data)-1); // StringToCharArray appends a terminating null; strip it from the POST body

   string headers="Content-Type: application/json\r\n";
   headers+="x-api-key: "+apiKey+"\r\n";
   headers+="anthropic-version: 2023-06-01\r\n";

   uchar result[];
   string resultHeaders;
   ResetLastError();
   int status=WebRequest("POST",apiUrl,headers,10000,data,result,resultHeaders);

   if(status==-1)
     {
      int err=GetLastError();
      errorOut=StringFormat("WebRequest failed (error %d). If this is 4060/5203, add '%s' under "+
                             "Tools -> Options -> Expert Advisors -> Allow WebRequest for listed URL.",err,apiUrl);
      return false;
     }
   if(status>=400)
     {
      errorOut=StringFormat("LLM API returned HTTP %d: %s",status,CharArrayToString(result,0,WHOLE_ARRAY,CP_UTF8));
      return false;
     }

   string responseJson=CharArrayToString(result,0,WHOLE_ARRAY,CP_UTF8);
   string decisionText=LTMS_ExtractAnthropicText(responseJson);
   if(StringLen(decisionText)==0)
     {
      errorOut="Could not extract text content from LLM response: "+responseJson;
      return false;
     }

   string dirStr=LTMS_JsonGetString(decisionText,"direction","NO_TRADE");
   if(dirStr=="BUY") decision.direction=DIR_BUY;
   else if(dirStr=="SELL") decision.direction=DIR_SELL;
   else decision.direction=DIR_NO_TRADE;

   decision.confidence  = LTMS_JsonGetDouble(decisionText,"confidence",0.0);
   decision.riskRating  = LTMS_JsonGetString(decisionText,"risk","High");
   decision.entry       = LTMS_JsonGetDouble(decisionText,"entry",0.0);
   decision.sl          = LTMS_JsonGetDouble(decisionText,"sl",0.0);
   decision.tp1         = LTMS_JsonGetDouble(decisionText,"tp1",0.0);
   decision.tp2         = LTMS_JsonGetDouble(decisionText,"tp2",0.0);
   decision.tp3         = LTMS_JsonGetDouble(decisionText,"tp3",0.0);
   decision.reason      = LTMS_JsonGetString(decisionText,"reason","");
   decision.valid       = true;
   return true;
  }

#endif // LTMS_LLMBRIDGE_MQH
