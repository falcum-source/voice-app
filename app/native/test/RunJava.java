// Runs Android's copy of the chain (MicChain.java) over the C runner's input: java -cp <out> RunJava < c.txt > java.txt
import com.destinovacall.app.MicChain;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.ArrayList;

public class RunJava {
  public static void main(String[] args) throws Exception {
    BufferedReader in = new BufferedReader(new InputStreamReader(System.in));
    ArrayList<Float> rows = new ArrayList<>();
    for (String line; (line = in.readLine()) != null; ) rows.add(Float.parseFloat(line.split(" ")[0]));
    MicChain.Settings s = new MicChain.Settings();
    s.boost = 2; s.level = true; s.comp = true;
    MicChain chain = new MicChain(48000, 32768, s);
    float[] block = new float[480];
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < rows.size(); i += 480) {
      for (int j = 0; j < 480; j++) block[j] = rows.get(i + j) * 32768;
      chain.process(block, 480);
      for (int j = 0; j < 480; j++) out.append(block[j] / 32768).append('\n');
    }
    System.out.print(out);
  }
}
