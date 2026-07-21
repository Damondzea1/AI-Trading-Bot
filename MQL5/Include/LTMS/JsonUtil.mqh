//+------------------------------------------------------------------+
//| JsonUtil.mqh                                                     |
//| Minimal, dependency-free JSON helpers. This is NOT a general     |
//| RFC 8259 parser -- it only needs to (a) serialize our own flat   |
//| snapshot struct, and (b) pull named fields out of the flat JSON  |
//| object we instruct the LLM to reply with. Both shapes are known  |
//| and controlled by us, so string-scanning is sufficient and a lot |
//| lighter than a full recursive-descent parser.                    |
//+------------------------------------------------------------------+
#ifndef LTMS_JSONUTIL_MQH
#define LTMS_JSONUTIL_MQH

string LTMS_JsonEscape(const string s)
  {
   string out=s;
   StringReplace(out,"\\","\\\\");
   StringReplace(out,"\"","\\\"");
   StringReplace(out,"\n"," ");
   StringReplace(out,"\r"," ");
   StringReplace(out,"\t"," ");
   return out;
  }

string LTMS_JsonUnescape(const string s)
  {
   string out=s;
   StringReplace(out,"\\\"","\"");
   StringReplace(out,"\\n","\n");
   StringReplace(out,"\\\\","\\");
   return out;
  }

//+------------------------------------------------------------------+
//| Locate "key": in json, return position right after the colon, or |
//| -1 if the key is not present.                                    |
//+------------------------------------------------------------------+
int LTMS_JsonValuePos(const string json,const string key)
  {
   int keyPos = StringFind(json,"\""+key+"\"");
   if(keyPos<0) return -1;
   int colonPos = StringFind(json,":",keyPos);
   if(colonPos<0) return -1;
   int p=colonPos+1;
   int len=StringLen(json);
   while(p<len && StringGetCharacter(json,p)==' ') p++;
   return p;
  }

string LTMS_JsonGetString(const string json,const string key,const string defaultValue="")
  {
   int p=LTMS_JsonValuePos(json,key);
   if(p<0) return defaultValue;
   int len=StringLen(json);
   if(p>=len || StringGetCharacter(json,p)!='"') return defaultValue;
   p++; // skip opening quote
   int start=p;
   while(p<len)
     {
      ushort ch=StringGetCharacter(json,p);
      if(ch=='\\') { p+=2; continue; }
      if(ch=='"') break;
      p++;
     }
   if(p>=len) return defaultValue;
   string raw=StringSubstr(json,start,p-start);
   return LTMS_JsonUnescape(raw);
  }

double LTMS_JsonGetDouble(const string json,const string key,const double defaultValue=0.0)
  {
   int p=LTMS_JsonValuePos(json,key);
   if(p<0) return defaultValue;
   int len=StringLen(json);
   int start=p;
   while(p<len)
     {
      ushort ch=StringGetCharacter(json,p);
      if(ch==','||ch=='}'||ch==']'||ch==' '||ch=='\n'||ch=='\r'||ch=='\t') break;
      p++;
     }
   string raw=StringSubstr(json,start,p-start);
   StringReplace(raw,"\"","");
   if(StringLen(raw)==0) return defaultValue;
   return StringToDouble(raw);
  }

//+------------------------------------------------------------------+
//| Pull the assistant's text out of an Anthropic Messages API reply:|
//| {"content":[{"type":"text","text":"..."}], ...}                  |
//+------------------------------------------------------------------+
string LTMS_ExtractAnthropicText(const string json)
  {
   int contentPos = StringFind(json,"\"content\"");
   if(contentPos<0) return "";
   int textKeyPos = StringFind(json,"\"text\"",contentPos);
   if(textKeyPos<0) return "";
   int colonPos = StringFind(json,":",textKeyPos);
   if(colonPos<0) return "";
   int p=colonPos+1;
   int len=StringLen(json);
   while(p<len && StringGetCharacter(json,p)==' ') p++;
   if(p>=len || StringGetCharacter(json,p)!='"') return "";
   p++;
   int start=p;
   while(p<len)
     {
      ushort ch=StringGetCharacter(json,p);
      if(ch=='\\') { p+=2; continue; }
      if(ch=='"') break;
      p++;
     }
   if(p>=len) return "";
   return LTMS_JsonUnescape(StringSubstr(json,start,p-start));
  }

#endif // LTMS_JSONUTIL_MQH
