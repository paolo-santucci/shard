// SPDX-License-Identifier: AGPL-3.0-only

/// Portable shared templates have no arbitrary text or executable syntax.
/// Local export templates retain their full customization independently.
/// Fixed lines are deliberately enumerated so secrets, paths, URLs, embeds,
/// raw HTML and script/plugin expressions cannot enter the shared template.
const _headings = {
  'Article','Content','Transcript','Description','Personal notes','Notes',
  'Articolo','Contenuto','Trascrizione','Descrizione','Note personali','Note',
};
const _variables = {'{{frontmatter}}','{{title}}','{{content}}','{{notes}}'};
const _titleLines = {'{{title}}','# {{title}}','## {{title}}','### {{title}}'};

bool isPortableTemplate(Object? value) {
  if(value is! String || value.length>4096) return false;
  final lines=value.split('\n');
  if(lines.length>100 || lines.first!='{{frontmatter}}') return false;
  var titles=0;
  var content=0;
  var notes=0;
  var frontmatter=0;
  for(final line in lines) {
    if(line.isEmpty || line=='---') continue;
    if(_titleLines.contains(line)) {
      if(++titles>1) return false;
    } else if(line=='{{content}}') {
      if(++content>1) return false;
    } else if(line=='{{notes}}') {
      if(++notes>1) return false;
    } else if(line=='{{frontmatter}}') {
      if(++frontmatter>1) return false;
    } else if(_variables.contains(line)) {
      return false;
    } else if(!['# ','## ','### '].any((prefix)=>
      line.startsWith(prefix) && _headings.contains(line.substring(prefix.length)))) {
      return false;
    }
  }
  return frontmatter==1 && content==1;
}
