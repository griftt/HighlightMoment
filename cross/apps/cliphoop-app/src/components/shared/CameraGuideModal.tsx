import React, { useState } from 'react';
import { Camera, RotateCw, Sun, X } from 'lucide-react';
import { useI18n } from '../../i18n/I18nContext';

interface CameraGuideModalProps {
  variant: 'macos' | 'ios';
  onClose: () => void;
}

export const CameraGuideModal: React.FC<CameraGuideModalProps> = ({
  variant,
  onClose,
}) => {
  const { locale, t } = useI18n();
  const isCN = locale === 'zh-CN';
  const [macTab, setMacTab] = useState<0 | 1 | 2>(0);

  if (variant === 'ios') {
    // 1:1 Replica of iOS V3 IOSCameraGuideSheet.swift
    return (
      <div
        className="ios-shell"
        data-testid="ios-camera-guide-sheet"
        style={{ position: 'absolute', inset: 0, zIndex: 55 }}
      >
        <div
          className="ios-ambient-glow"
          style={{
            background:
              'radial-gradient(92% 48% at 90% 7%, rgba(255,107,26,0.56) 0%, rgba(214,78,12,0.33) 36%, rgba(86,30,6,0.14) 64%, transparent 88%)',
          }}
        />
        <header
          style={{
            position: 'relative',
            zIndex: 2,
            padding: 'calc(14px + env(safe-area-inset-top)) 18px 10px',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: 10,
          }}
        >
          <div>
            <div style={{ fontSize: 19, fontWeight: 700, color: '#F8F6F4' }}>
              {isCN ? '拍摄与画质指南' : 'Camera & Quality Guide'}
            </div>
            <div style={{ fontSize: 12, color: 'var(--ios-text-2)', marginTop: 2 }}>
              {isCN
                ? '画面清晰 + 完整篮筐入画 = 最高识别准确率'
                : 'Clear footage + full rim in frame = highest accuracy'}
            </div>
          </div>
          <button
            type="button"
            className="ios-circle-btn"
            style={{ width: 32, height: 32, minWidth: 32 }}
            aria-label={t('common.close')}
            onClick={onClose}
          >
            <X size={15} />
          </button>
        </header>

        <div
          className="ios-scroll"
          style={{ paddingTop: 4, display: 'grid', gap: 12, alignContent: 'start' }}
        >
          {/* Card 1: Fixed Mount (Highlighted) */}
          <div className="ios-glass-card ios-glass-card-hi" style={{ overflow: 'hidden' }}>
            <div
              style={{
                position: 'relative',
                height: 114,
                background:
                  'radial-gradient(circle at 72% 45%, rgba(255,107,26,0.24), rgba(10,9,9,0.94) 72%)',
              }}
            >
              <span
                style={{
                  position: 'absolute',
                  top: 8,
                  left: 10,
                  padding: '3px 8px',
                  borderRadius: 999,
                  fontSize: 10.5,
                  fontWeight: 700,
                  color: '#FFB878',
                  background: 'rgba(255,107,26,0.24)',
                  border: '0.8px solid rgba(255,148,82,0.45)',
                }}
              >
                {isCN ? '固定机位 · 最佳' : 'Fixed Mount · Best'}
              </span>
              <svg viewBox="0 0 260 114" style={{ width: '100%', height: '100%' }}>
                {/* Tripod + phone */}
                <path d="M44 88 L56 64 L68 88 M56 64 L56 90" stroke="rgba(255,255,255,0.65)" strokeWidth="2" />
                <rect x="49" y="48" width="14" height="18" rx="3" fill="#1D1A19" stroke="#FFFFFF" strokeWidth="1.5" />
                {/* FOV Cone */}
                <polygon points="63,56 188,24 188,88" fill="rgba(255,107,26,0.12)" />
                {/* Backboard & Rim */}
                <rect x="188" y="24" width="38" height="24" rx="2" fill="rgba(255,255,255,0.08)" stroke="#FFFFFF" strokeWidth="1.5" />
                <line x1="196" y1="45" x2="218" y2="45" stroke="#FF6B1A" strokeWidth="3" strokeLinecap="round" />
                {/* Orange 4-corner lock brackets */}
                <path d="M191 37 H197 M191 37 V43 M223 37 H217 M223 37 V43 M191 55 H197 M191 55 V49 M223 55 H217 M223 55 V49" stroke="#FF8C42" strokeWidth="1.6" />
                {/* Shot arc & basketball */}
                <path d="M114 78 Q160 14 206 44" fill="none" stroke="#FF8C42" strokeDasharray="4 4" strokeWidth="1.6" />
                <circle cx="152" cy="36" r="6" fill="#FF6B1A" stroke="#FFFFFF" strokeWidth="1" />
              </svg>
            </div>
            <div style={{ padding: '11px 13px', borderTop: '1px solid var(--ios-hairline)' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <strong style={{ fontSize: 14.5 }}>
                  {isCN ? '三脚架 / 栏杆固定' : 'Tripod or Fence Mount'}
                </strong>
                <span style={{ fontSize: 11, fontWeight: 600, color: '#FF8C42' }}>
                  {isCN ? '自动锁筐' : 'Auto Rim Lock'}
                </span>
              </div>
              <div style={{ fontSize: 12, color: 'var(--ios-text-2)', marginTop: 4 }}>
                {isCN
                  ? '开局校准后全程锁筐追踪，最稳最高精度。'
                  : 'Locks onto the hoop once and tracks every shot with highest precision.'}
              </div>
            </div>
          </div>

          {/* Card 2: Dynamic Mount */}
          <div className="ios-glass-card" style={{ overflow: 'hidden' }}>
            <div
              style={{
                position: 'relative',
                height: 114,
                background: 'rgba(12,11,11,0.88)',
              }}
            >
              <span
                style={{
                  position: 'absolute',
                  top: 8,
                  left: 10,
                  padding: '3px 8px',
                  borderRadius: 999,
                  fontSize: 10.5,
                  fontWeight: 600,
                  color: 'rgba(255,255,255,0.85)',
                  background: 'rgba(255,255,255,0.1)',
                  border: '0.8px solid rgba(255,255,255,0.2)',
                }}
              >
                {isCN ? '动态机位 · 支持' : 'Dynamic · Supported'}
              </span>
              <svg viewBox="0 0 260 114" style={{ width: '100%', height: '100%' }}>
                <rect x="46" y="48" width="16" height="22" rx="3" transform="rotate(-12 54 59)" fill="#1D1A19" stroke="#FFFFFF" strokeWidth="1.5" />
                <path d="M32 62 C30 50 38 42 48 40" fill="none" stroke="#FF8C42" strokeWidth="1.5" strokeDasharray="3 2" />
                <polygon points="62,56 184,28 184,84" fill="rgba(255,255,255,0.06)" />
                <circle cx="202" cy="46" r="18" fill="none" stroke="#FF8C42" strokeWidth="1.6" strokeDasharray="4 3" />
                <line x1="191" y1="46" x2="213" y2="46" stroke="#FF6B1A" strokeWidth="3" strokeLinecap="round" />
                <circle cx="150" cy="44" r="5" fill="#FF6B1A" opacity="0.55" />
                <circle cx="176" cy="36" r="5.5" fill="#FF6B1A" stroke="#FFFFFF" strokeWidth="1" />
              </svg>
            </div>
            <div style={{ padding: '11px 13px', borderTop: '1px solid var(--ios-hairline)' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <strong style={{ fontSize: 14.5 }}>
                  {isCN ? '手持 / 云台摇镜' : 'Handheld or Gimbal Panning'}
                </strong>
                <span style={{ fontSize: 11, fontWeight: 600, color: 'var(--ios-text-2)' }}>
                  {isCN ? '逐帧追踪' : 'Live Tracking'}
                </span>
              </div>
              <div style={{ fontSize: 12, color: 'var(--ios-text-2)', marginTop: 4 }}>
                {isCN
                  ? '每帧动态定位篮筐，兼容手持跟拍与切镜。'
                  : 'Re-tracks the rim every frame to handle panning and camera cuts.'}
              </div>
            </div>
          </div>

          {/* Card 3: Resolution Quality Card (4K / 1080p / <=720p) */}
          <div className="ios-glass-card ios-glass-card-hi" style={{ padding: 12, display: 'grid', gap: 10 }}>
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 8 }}>
              <div
                style={{
                  padding: '9px 4px',
                  borderRadius: 12,
                  textAlign: 'center',
                  background: 'linear-gradient(180deg, rgba(255,107,26,0.28), rgba(255,107,26,0.1))',
                  border: '1px solid rgba(255,140,66,0.65)',
                }}
              >
                <div className="mono" style={{ fontSize: 16, fontWeight: 800, color: '#FFB878' }}>4K</div>
                <div style={{ fontSize: 10.5, fontWeight: 600, color: '#FF8C42' }}>
                  {isCN ? '最准推荐' : 'Best Accuracy'}
                </div>
              </div>
              <div
                style={{
                  padding: '9px 4px',
                  borderRadius: 12,
                  textAlign: 'center',
                  background: 'rgba(255,107,26,0.14)',
                  border: '1px solid var(--ios-glass-hi-border)',
                }}
              >
                <div className="mono" style={{ fontSize: 16, fontWeight: 800, color: '#FFFFFF' }}>1080p</div>
                <div style={{ fontSize: 10.5, fontWeight: 600, color: 'rgba(255,255,255,0.84)' }}>
                  {isCN ? '推荐下限' : 'Minimum'}
                </div>
              </div>
              <div
                style={{
                  padding: '9px 4px',
                  borderRadius: 12,
                  textAlign: 'center',
                  background: 'rgba(255,255,255,0.04)',
                  border: '1px solid var(--ios-hairline)',
                }}
              >
                <div className="mono" style={{ fontSize: 16, fontWeight: 800, color: 'var(--ios-text-3)' }}>≤720p</div>
                <div style={{ fontSize: 10.5, fontWeight: 600, color: 'var(--ios-text-3)' }}>
                  {isCN ? '尽量避免' : 'Avoid'}
                </div>
              </div>
            </div>

            <div style={{ fontSize: 12, color: 'var(--ios-text-2)', lineHeight: 1.45 }}>
              {isCN
                ? '建议录制至少 1080p、优先 4K（30/60fps），确保远景篮球与篮网边缘清晰。'
                : 'Record at least 1080p, preferably 4K (30/60fps), so distant basketball and net edges stay crisp.'}
            </div>
          </div>

          {/* 2 Compact Tip Pills */}
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 9 }}>
            <div className="ios-glass-card" style={{ padding: 10, display: 'flex', gap: 9, alignItems: 'center' }}>
              <span
                style={{
                  width: 30,
                  height: 30,
                  borderRadius: 9,
                  background: 'rgba(255,255,255,0.08)',
                  display: 'grid',
                  placeItems: 'center',
                  color: '#FF8C42',
                  flexShrink: 0,
                }}
              >
                <RotateCw size={14} />
              </span>
              <div>
                <div style={{ fontSize: 12, fontWeight: 700 }}>
                  {isCN ? '倒置拍摄可用' : '180° Upside-Down OK'}
                </div>
                <div style={{ fontSize: 10.5, color: 'var(--ios-text-2)' }}>
                  {isCN ? '导入一键翻转' : '1-tap flip on import'}
                </div>
              </div>
            </div>
            <div className="ios-glass-card" style={{ padding: 10, display: 'flex', gap: 9, alignItems: 'center' }}>
              <span
                style={{
                  width: 30,
                  height: 30,
                  borderRadius: 9,
                  background: 'rgba(255,255,255,0.08)',
                  display: 'grid',
                  placeItems: 'center',
                  color: '#FF8C42',
                  flexShrink: 0,
                }}
              >
                <Sun size={14} />
              </span>
              <div>
                <div style={{ fontSize: 12, fontWeight: 700 }}>
                  {isCN ? '避免强逆光' : 'Avoid Hard Backlight'}
                </div>
                <div style={{ fontSize: 10.5, color: 'var(--ios-text-2)' }}>
                  {isCN ? '勿直对太阳/顶灯' : 'Keep sun off lens'}
                </div>
              </div>
            </div>
          </div>
        </div>

        {/* Sticky Bottom Pure White CTA */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            zIndex: 5,
            padding: '20px 18px calc(16px + env(safe-area-inset-bottom))',
            background:
              'linear-gradient(180deg, transparent 0%, rgba(8,7,7,0.92) 38%, #080707 100%)',
          }}
        >
          <button
            type="button"
            className="ios-btn-primary"
            style={{ width: '100%' }}
            onClick={onClose}
          >
            {t('guide.got_it')}
          </button>
        </div>
      </div>
    );
  }

  // 1:1 Replica of macOS CameraGuideSheet.swift (750x625 modal, 3 segmented tabs)
  return (
    <div className="modal-backdrop" onClick={onClose} data-testid="mac-camera-guide-modal">
      <div
        onClick={(e) => e.stopPropagation()}
        style={{
          width: 'min(750px, 94vw)',
          maxHeight: '88vh',
          display: 'flex',
          flexDirection: 'column',
          borderRadius: 20,
          overflow: 'hidden',
          background:
            'radial-gradient(circle at 50% 0%, color-mix(in srgb, var(--mac-accent) 10%, transparent), var(--mac-dark-bg) 52%)',
          border: '1px solid rgba(255,255,255,0.14)',
          boxShadow: '0 14px 36px rgba(0,0,0,0.68)',
        }}
      >
        <div
          style={{
            padding: '14px 20px',
            background: 'rgba(0,0,0,0.28)',
            borderBottom: '1px solid rgba(255,255,255,0.08)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: 12,
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
            <span
              style={{
                width: 30,
                height: 30,
                borderRadius: 8,
                background: 'color-mix(in srgb, var(--mac-accent) 16%, transparent)',
                color: 'var(--mac-accent)',
                display: 'grid',
                placeItems: 'center',
              }}
            >
              <Camera size={15} />
            </span>
            <div>
              <div style={{ fontSize: 15, fontWeight: 700 }}>
                {isCN ? '拍摄与识别指南' : 'Camera & Detection Guide'}
              </div>
              <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                {isCN
                  ? '支持固定与动态双机位自动识筐；三脚架固定机位最稳'
                  : 'Auto hoop tracking for fixed & dynamic cameras; fixed tripod is most accurate'}
              </div>
            </div>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <div
              style={{
                display: 'inline-flex',
                background: 'rgba(255,255,255,0.06)',
                padding: 3,
                borderRadius: 8,
                gap: 3,
              }}
            >
              {(
                [
                  [0, isCN ? '最佳机位' : 'Camera Setup'],
                  [1, isCN ? '自由机位' : 'Free Angle'],
                  [2, isCN ? '识别原理' : 'Detection Logic'],
                ] as const
              ).map(([idx, label]) => (
                <button
                  key={idx}
                  type="button"
                  style={{
                    padding: '5px 11px',
                    borderRadius: 6,
                    fontSize: 12,
                    fontWeight: macTab === idx ? 600 : 500,
                    background:
                      macTab === idx ? 'rgba(255,255,255,0.14)' : 'transparent',
                    color: macTab === idx ? '#FFFFFF' : 'var(--text-secondary)',
                  }}
                  onClick={() => setMacTab(idx)}
                >
                  {label}
                </button>
              ))}
            </div>
            <button
              type="button"
              className="pill-secondary"
              style={{ padding: 6 }}
              onClick={onClose}
            >
              <X size={15} />
            </button>
          </div>
        </div>

        <div style={{ padding: 20, overflowY: 'auto', display: 'grid', gap: 16 }}>
          {macTab === 0 && (
            <>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 14 }}>
                <div className="glass-card" style={{ padding: 14, display: 'grid', gap: 8 }}>
                  <span className="badge badge-amber" style={{ justifySelf: 'start' }}>01</span>
                  <strong style={{ fontSize: 14 }}>
                    {isCN ? '篮下立柱机位' : 'Hoop Pole Mount'}
                  </strong>
                  <span style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                    {isCN
                      ? '固定在篮下立柱中轴或场边三脚架，朝向半场，画面稳固无抖动。'
                      : 'Mount centered on the hoop pole or sideline tripod facing half-court.'}
                  </span>
                </div>
                <div className="glass-card" style={{ padding: 14, display: 'grid', gap: 8 }}>
                  <span className="badge badge-emerald" style={{ justifySelf: 'start' }}>02</span>
                  <strong style={{ fontSize: 14 }}>
                    {isCN ? '理想取景画面' : 'Ideal Framing'}
                  </strong>
                  <span style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                    {isCN
                      ? '篮筐与完整篮网位于画面居中偏上，半场攻防清晰入画（推荐 1080p/4K 30–60fps）。'
                      : 'Full rim & net positioned top-center with clear half-court visibility (1080p/4K 30–60fps).'}
                  </span>
                </div>
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 12 }}>
                {[
                  [
                    isCN ? '拍全篮筐' : 'Full Rim in View',
                    isCN ? '✓ 篮筐完整居中偏上' : '✓ Full rim top-center',
                    isCN ? '✕ 切掉篮筐或只拍到网' : '✕ Rim cut off or net only',
                  ],
                  [
                    isCN ? '立柱固定' : 'Pole Stability',
                    isCN ? '✓ 磁吸或三脚架稳固固定' : '✓ Tripod or firm strap mount',
                    isCN ? '✕ 手持剧烈晃动' : '✕ Shaky handheld motion',
                  ],
                  [
                    isCN ? '视野与光线' : 'Clarity & Light',
                    isCN ? '✓ 超广角兼顾篮筐与半场' : '✓ Wide FOV covers rim + court',
                    isCN ? '✕ 焦段过窄或顶灯过曝' : '✕ Narrow FOV or glare',
                  ],
                ].map(([title, good, bad]) => (
                  <div key={title} className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                    <strong style={{ fontSize: 13 }}>{title}</strong>
                    <span style={{ fontSize: 11.5, color: 'var(--mac-green)' }}>{good}</span>
                    <span style={{ fontSize: 11.5, color: 'var(--mac-red)' }}>{bad}</span>
                  </div>
                ))}
              </div>
            </>
          )}
          {macTab === 1 && (
            <div className="glass-card" style={{ padding: 18, display: 'grid', gap: 10 }}>
              <strong style={{ fontSize: 15 }}>
                {isCN ? '侧面 / 斜角 / 手持动态机位' : 'Side / Oblique / Dynamic Angles'}
              </strong>
              <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)', lineHeight: 1.6 }}>
                {isCN
                  ? '遇到侧角、底角或远景机位时：固定机位可在导入向导第 3 步开启「手动标注篮筐」（标满 3/8/12 帧达到可用/优秀/完美）；手持跟拍或频繁切镜则切换为「动态机位」，每帧自动追踪篮筐位置。'
                  : 'For side, corner, or distant views: enable Manual Hoop Marking (3/8/12 frames) in Fixed mode, or switch to Dynamic mode for per-frame rim tracking during handheld panning.'}
              </p>
            </div>
          )}
          {macTab === 2 && (
            <div className="glass-card" style={{ padding: 18, display: 'grid', gap: 10 }}>
              <strong style={{ fontSize: 15 }}>
                {isCN ? '本地穿网双阶段状态机' : 'On-Device Two-Stage Net-Pass Detection'}
              </strong>
              <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)', lineHeight: 1.6 }}>
                {isCN
                  ? 'ClipHoop 全程离线运行内置 YOLO26 + OC-SORT 追踪模型：锁定篮筐进入区与篮网穿过区，当篮球连续穿越上沿并落入篮网区后触发确认进球，并按前置/后置时长自动无损切片。'
                  : 'ClipHoop runs bundled offline YOLO26 + OC-SORT models: after locking the rim entry and net exit zones, confirmed downward passes trigger automatic highlight clipping using your lead/trail buffers.'}
              </p>
            </div>
          )}
        </div>

        <div
          style={{
            padding: '12px 20px',
            background: 'rgba(0,0,0,0.26)',
            borderTop: '1px solid rgba(255,255,255,0.08)',
            display: 'flex',
            justifyContent: 'flex-end',
          }}
        >
          <button
            type="button"
            className="mac-btn mac-btn-primary mac-btn-regular"
            style={{
              background: 'linear-gradient(90deg, var(--mac-accent), var(--mac-red))',
              paddingInline: 22,
            }}
            onClick={onClose}
          >
            {t('guide.got_it')}
          </button>
        </div>
      </div>
    </div>
  );
};
