import 'package:asmr_client/data/remote/japanese_asmr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('archive resolves RJ from the canonical cover filename', () {
    final page = const JapaneseAsmrParser().parseArchive('''
<html><body><main class="site-main"><ul>
  <li class="site-archive-post post-153272">
    <h2 class="entry-title"><a href="/153272/">Quiet room</a></h2>
    <div class="entry-preview">
      <img src="https://pic.weeabo0.xyz/RJ01794071_img_main.jpg">
    </div>
  </li>
</ul></main></body></html>
''', pageUri: Uri.parse('https://japaneseasmr.com/'));

    expect(page.items.single.postId, '153272');
    expect(page.items.single.rj, 'RJ01794071');
  });
}
