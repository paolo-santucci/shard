import 'package:shard_core/portable_template.dart';
import 'package:test/test.dart';

void main() {
  test('portable templates permit structural customization only', () {
    expect(isPortableTemplate('{{frontmatter}}\n\n# {{title}}\n\n{{content}}\n\n{{notes}}\n'),isTrue);
    expect(isPortableTemplate('{{frontmatter}}\n## Note\n{{notes}}\n---\n## Articolo\n{{content}}'),isTrue);
    for(final value in [
      '{{content}}',
      '{{frontmatter}}\n{{content}}\n{{content}}',
      '{{frontmatter}}\n{{content}}\n{{frontmatter}}',
      '{{frontmatter}}\n{{content}}\n/home/person/private',
      '{{frontmatter}}\n{{content}}\n![[private]]',
      '{{frontmatter}}\n{{content}}\nhttps://example.test?token=x',
      '{{frontmatter}}\n{{content}}\n<script>test</script>',
      '{{frontmatter}}\n{{content}}\n{{unsupported}}',
      '{{frontmatter}}\n{{content}}\ncustom secret text',
    ]) {
      expect(isPortableTemplate(value),isFalse);
    }
  });
}
