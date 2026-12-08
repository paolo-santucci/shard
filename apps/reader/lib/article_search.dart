// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter/material.dart';
import 'l10n/generated/app_localizations.dart';

typedef ArticleMatch=({String before,String match,String after});

/// Literal case-insensitive search over the sanitized plain-text representation.
/// Never interpret user input as regex or alter the original Markdown.
List<ArticleMatch> articleMatches(String text,String raw) {
  final query=raw.trim();
  if(query.isEmpty || query.length>256) return [];
  final pattern=RegExp(RegExp.escape(query),caseSensitive:false,unicode:true);
  return [
    for(final match in pattern.allMatches(text).take(500))
      (before:text.substring((match.start-70).clamp(0,text.length),match.start),
       match:match.group(0)!,
       after:text.substring(match.end,(match.end+70).clamp(0,text.length))),
  ];
}

int readingMinutes(String text) =>
  (RegExp(r'\S+').allMatches(text).length/220).ceil();

class ArticleSearchDialog extends StatefulWidget {
  const ArticleSearchDialog(this.text,{super.key});
  final String text;
  @override
  State<ArticleSearchDialog> createState()=>_ArticleSearchDialogState();
}
class _ArticleSearchDialogState extends State<ArticleSearchDialog> {
  String _query='';
  List<ArticleMatch> _matches=[];
  @override
  Widget build(BuildContext context) {
    final labels=AppLocalizations.of(context)!;
    return AlertDialog(title:Text(labels.articleSearch),
      content:SizedBox(width:560,height:380,child:Column(children:[
        TextField(autofocus:true,maxLength:256,
          decoration:InputDecoration(labelText:labels.articleSearch),
          onChanged:(value)=>setState((){
            _query=value;
            _matches=articleMatches(widget.text,value);
          })),
        if(_query.trim().isNotEmpty)
          Text(labels.articleMatches+': '+_matches.length.toString()+(_matches.length==500?'+':'')),
        Expanded(child:ListView.builder(itemCount:_matches.length,itemBuilder:(context,index){
          final result=_matches[index];
          return Padding(padding:const EdgeInsets.symmetric(vertical:8),
            child:SelectableText.rich(TextSpan(children:[
              TextSpan(text:result.before),
              TextSpan(text:result.match,style:TextStyle(
                backgroundColor:Theme.of(context).colorScheme.tertiaryContainer,
                color:Theme.of(context).colorScheme.onTertiaryContainer,fontWeight:FontWeight.bold)),
              TextSpan(text:result.after),
            ])));
        })),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(labels.cancel))]);
  }
}
