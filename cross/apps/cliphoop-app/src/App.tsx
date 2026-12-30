import React, { useEffect } from 'react';
import { ipc as defaultIpc } from './bridge/ipc';
import type { IpcClient } from './bridge/types';
import { DesktopApp } from './components/desktop/DesktopApp';
import { MobileApp } from './components/mobile/MobileApp';
import { useClipHoopStore } from './hooks/useClipHoopStore';
import {
  useViewportMode,
  type ViewportOverride,
} from './hooks/useViewportMode';
import { I18nProvider, useI18n } from './i18n/I18nContext';
import type { Locale } from './i18n';

export interface AppProps {
  client?: IpcClient;
  initialLocale?: Locale;
  initialViewportOverride?: ViewportOverride;
  skipMobileSplash?: boolean;
}

const ClipHoopRoot: React.FC<{
  client: IpcClient;
  initialViewportOverride?: ViewportOverride;
  skipMobileSplash?: boolean;
}> = ({ client, initialViewportOverride = 'auto', skipMobileSplash = false }) => {
  const { t } = useI18n();
  const store = useClipHoopStore(client);
  const { mode, override, setOverride } = useViewportMode(
    initialViewportOverride
  );

  useEffect(() => {
    if (!store.toast) return;
    const timer = setTimeout(() => store.dismissToast(), 3400);
    return () => clearTimeout(timer);
  }, [store.dismissToast, store.toast]);

  return (
    <>
      {mode === 'desktop' ? (
        <DesktopApp
          store={store}
          viewportOverride={override}
          onChangeViewportOverride={setOverride}
        />
      ) : (
        <div className="ios-viewport-stage" data-testid="ios-viewport-stage">
          <div className="ios-phone-frame" data-testid="ios-phone-frame">
            <MobileApp
              store={store}
              skipSplash={skipMobileSplash}
              onSwitchToDesktop={() => setOverride('desktop')}
            />
          </div>
        </div>
      )}

      {store.toast && (
        <div className="toast-banner" role="status">
          <span>{store.toast.text}</span>
          {store.toast.undoClipId && (
            <button
              type="button"
              className="badge badge-amber"
              onClick={() => {
                if (store.toast?.undoClipId) {
                  void store.updateClipVerdict(store.toast.undoClipId, 'keep');
                }
                store.dismissToast();
              }}
            >
              {t('library.undo')}
            </button>
          )}
        </div>
      )}
    </>
  );
};

export const App: React.FC<AppProps> = ({
  client = defaultIpc,
  initialLocale,
  initialViewportOverride = 'auto',
  skipMobileSplash = false,
}) => (
  <I18nProvider initialLocale={initialLocale}>
    <ClipHoopRoot
      client={client}
      initialViewportOverride={initialViewportOverride}
      skipMobileSplash={skipMobileSplash}
    />
  </I18nProvider>
);

export default App;
