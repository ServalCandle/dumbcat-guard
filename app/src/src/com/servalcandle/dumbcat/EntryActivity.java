package com.servalcandle.dumbcat;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * Invisible trampoline used as the target of the launcher aliases.
 * It immediately hands over to MainActivity and finishes, so the running task
 * belongs to MainActivity (not to the alias). That way switching the launcher
 * icon (enabling one alias, disabling another) never closes the app's task.
 */
public class EntryActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent next = new Intent(this, MainActivity.class);
        Intent from = getIntent();
        if (from != null && from.getExtras() != null) next.putExtras(from.getExtras());
        next.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
        startActivity(next);
        finish();
        overridePendingTransition(0, 0);
    }
}
